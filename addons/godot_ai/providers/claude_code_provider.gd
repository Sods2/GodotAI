@tool
class_name ClaudeCodeProvider
extends ProviderBase

## Claude through the official Claude Code CLI, using the person's Claude
## subscription. The plugin runs `claude -p` with stream-json input and output
## and keeps one CLI process per conversation, so Claude keeps its own history,
## reads and edits project files with its tools, and asks the panel before it
## does anything that needs permission (--permission-prompt-tool stdio).
##
## The person signs in once with `claude auth login`. GodotAI never touches the
## CLI's credentials; it only starts the CLI and talks to it over its pipes.

signal session_changed(session_id: String)

const PERSONA := "You are running inside the Godot editor through the GodotAI plugin. The working directory is the root of the Godot project, which Godot calls res://. Use Godot 4 and GDScript 2.0. The person reads your replies in a narrow editor dock, so keep them short and put code changes in the files with your tools instead of pasting whole files."

## Tools that need a terminal UI the panel does not have.
const DISALLOWED_TOOLS := "AskUserQuestion"

const DENY_MESSAGE := "The user declined this in the GodotAI panel. Do not retry it; ask what they would like instead."

## How long to wait for an interrupted turn to wind down before restarting the CLI.
const DRAIN_TIMEOUT_SEC := 8.0

var claude_path_override: String = ""
var permission_mode: String = "default"
var session_id: String = ""

var _proc: ClaudeCliProcess = null
var _busy := false            # a turn is running
var _draining := false        # an interrupted turn has not sent its result yet
var _queued_content: String = ""  # message waiting for the drain to finish
var _turn_text := ""
var _delta_in_message := false  # text arrived as stream deltas for the current assistant message
var _req_counter := 0
var _pending_permissions: Dictionary = {}  # request_id -> request dict
var _spawned_model := ""
var _resuming := false
var _pending_content := ""    # last user content sent, resent once if --resume fails
var _got_init := false
var _persona_pending := false  # persona goes in the first message when it can't be an argument

func _init() -> void:
	super()
	model = "default"

func get_provider_name() -> String:
	return "Claude Code"

func supports_agent() -> bool:
	return true

## "default" uses the model the person's Claude account picks.
func get_available_models() -> Array[String]:
	return ["default", "opus", "sonnet", "haiku", "fable"]

## No API key: the CLI's own sign-in is used. Missing CLI is reported on send.
func is_configured() -> bool:
	return true

func is_busy() -> bool:
	return _busy or _draining

func find_executable() -> String:
	return ClaudeCli.find(claude_path_override)

# ── Sending ──────────────────────────────────────────────────────────────────

## Only the newest user message is sent: the CLI keeps the conversation.
## system_prompt carries the editor context for this turn (open script, scene).
func send_message(messages: Array, system_prompt: String = "") -> void:
	var text := ""
	for i in range(messages.size() - 1, -1, -1):
		var m = messages[i]
		if m is Dictionary and m.get("role") == "user":
			text = str(m.get("content", ""))
			break
	var content := text
	if not system_prompt.strip_edges().is_empty():
		content = "<editor_context>\n%s\n</editor_context>\n\n%s" % [system_prompt.strip_edges(), text]

	_cancelled = false
	_turn_text = ""
	_delta_in_message = false
	if _draining:
		_queued_content = content
		_busy = true
		return
	var err := _ensure_process()
	if not err.is_empty():
		response_error.emit(err)
		return
	_busy = true
	_send_user(content)

func _send_user(content: String) -> void:
	_pending_content = content
	if _persona_pending:
		_persona_pending = false
		content = "<plugin_instructions>\n%s\n</plugin_instructions>\n\n%s" % [PERSONA, content]
	_proc.send({
		"type": "user",
		"message": {"role": "user", "content": content},
		"parent_tool_use_id": null,
		"session_id": session_id,
	})

func cancel() -> void:
	_cancelled = true
	_queued_content = ""
	_clear_pending_permissions()
	if _busy and _proc and _proc.is_running():
		_draining = true
		_busy = false
		_send_control({"subtype": "interrupt"})
		_start_drain_watchdog()
	else:
		_busy = false

func respond_permission(request_id: String, decision: String) -> void:
	if not _pending_permissions.has(request_id):
		return
	var req: Dictionary = _pending_permissions[request_id]
	_pending_permissions.erase(request_id)
	var answer: Dictionary
	if decision == "deny":
		answer = {"behavior": "deny", "message": DENY_MESSAGE}
	else:
		answer = {"behavior": "allow", "updatedInput": req.get("input", {})}
		var suggestions = req.get("suggestions", [])
		if decision == "always" and suggestions is Array and not suggestions.is_empty():
			answer["updatedPermissions"] = suggestions
			for s in suggestions:
				if s is Dictionary and s.get("type") == "setMode":
					permission_mode = str(s.get("mode", permission_mode))
					permission_mode_changed.emit(permission_mode)
	if req.has("tool_use_id"):
		answer["toolUseID"] = req["tool_use_id"]
	_send_raw({
		"type": "control_response",
		"response": {"subtype": "success", "request_id": request_id, "response": answer},
	})

func set_permission_mode(mode: String) -> void:
	if mode == permission_mode:
		return
	permission_mode = mode
	if _proc and _proc.is_running():
		_send_control({"subtype": "set_permission_mode", "mode": mode})

## Switch models on the running CLI instead of restarting it.
func apply_model(new_model: String) -> void:
	model = new_model
	if _proc and _proc.is_running() and new_model != _spawned_model:
		_spawned_model = new_model
		_send_control({"subtype": "set_model", "model": null if new_model == "default" else new_model})

func reset_session() -> void:
	_stop_process()
	session_id = ""
	_busy = false
	_draining = false
	_queued_content = ""
	session_changed.emit("")

## Resume an earlier CLI conversation (from saved chat history) on next send.
func restore_session(id: String) -> void:
	if id == session_id:
		return
	_stop_process()
	session_id = id

# ── Process lifecycle ────────────────────────────────────────────────────────

func _ensure_process() -> String:
	if _proc and _proc.is_running():
		return ""
	var exe := find_executable()
	if exe.is_empty():
		if not claude_path_override.strip_edges().is_empty():
			return "Claude Code CLI not found at %s. Fix the path in Settings → Claude Code." % claude_path_override
		return "Claude Code CLI not found. Install Claude Code (%s), run `claude auth login` once, then send again." % ClaudeCli.INSTALL_URL
	if _proc == null:
		_proc = ClaudeCliProcess.new()
		_proc.name = "ClaudeCli"
		_proc.message_received.connect(_on_cli_message)
		_proc.exited.connect(_on_cli_exited)
	if _proc.get_parent() == null:
		if _parent_node == null:
			return "Claude Code provider is not attached to the editor."
		_parent_node.add_child(_proc)
	var args := PackedStringArray([
		"-p",
		"--input-format", "stream-json",
		"--output-format", "stream-json",
		"--verbose",
		"--include-partial-messages",
		"--permission-prompt-tool", "stdio",
		"--permission-mode", permission_mode,
		"--disallowedTools", DISALLOWED_TOOLS,
	])
	if not model.is_empty() and model != "default":
		args.append_array(["--model", model])
	_resuming = not session_id.is_empty()
	if _resuming:
		args.append_array(["--resume", session_id])
	var l := ClaudeCli.launch(exe, args)
	var launch_args: PackedStringArray = l.args
	# Through cmd.exe a quoted argument with spaces gets mangled, so the persona
	# rides along in the first message instead.
	_persona_pending = false
	if l.via_shell:
		_persona_pending = not _resuming
	else:
		launch_args.append_array(["--append-system-prompt", PERSONA])
	var err := _proc.start(l.path, launch_args, exe)
	if not err.is_empty():
		return err
	_spawned_model = model
	_got_init = false
	_send_control({"subtype": "initialize"})
	return ""

func _stop_process() -> void:
	_clear_pending_permissions()
	if _proc:
		_proc.stop()

func _on_cli_exited(code: int, stderr_tail: String) -> void:
	_clear_pending_permissions()
	var was_busy := _busy
	_busy = false
	_draining = false
	if _resuming and not _got_init and was_busy:
		# The saved conversation could not be resumed (deleted, other account).
		# Start a fresh one and send the message again.
		_resuming = false
		session_id = ""
		session_changed.emit("")
		var err := _ensure_process()
		if err.is_empty():
			_busy = true
			_send_user(_pending_content)
			return
		response_error.emit(err)
		return
	if was_busy and not _cancelled:
		var detail := stderr_tail.strip_edges()
		if detail.is_empty():
			detail = "Claude Code CLI stopped unexpectedly (exit code %d)." % code
		response_error.emit(_friendly_error(detail))
	elif _queued_content != "":
		var content := _queued_content
		_queued_content = ""
		var err := _ensure_process()
		if err.is_empty():
			_busy = true
			_send_user(content)
		else:
			response_error.emit(err)

func _start_drain_watchdog() -> void:
	if _parent_node == null or not _parent_node.is_inside_tree():
		return
	var timer := _parent_node.get_tree().create_timer(DRAIN_TIMEOUT_SEC)
	timer.timeout.connect(func():
		if not _draining:
			return
		# The interrupted turn never finished: restart the CLI on the same conversation.
		var content := _queued_content
		_queued_content = ""
		_draining = false
		_stop_process()
		if content != "":
			var err := _ensure_process()
			if err.is_empty():
				_busy = true
				_send_user(content)
			else:
				_busy = false
				response_error.emit(err)
	)

# ── Messages from the CLI ────────────────────────────────────────────────────

func _on_cli_message(msg: Dictionary) -> void:
	var t := str(msg.get("type", ""))
	match t:
		"system":
			if msg.get("subtype") == "init":
				_got_init = true
				_resuming = false
				var sid := str(msg.get("session_id", ""))
				if not sid.is_empty() and sid != session_id:
					session_id = sid
					session_changed.emit(sid)
				var mode := str(msg.get("permissionMode", ""))
				if not mode.is_empty() and mode != permission_mode and mode in ["default", "acceptEdits", "plan"]:
					permission_mode = mode
					permission_mode_changed.emit(mode)
		"stream_event":
			_on_stream_event(msg)
		"assistant":
			_on_assistant(msg)
		"user":
			_on_user(msg)
		"control_request":
			_on_control_request(msg)
		"control_cancel_request":
			var rid := str(msg.get("request_id", ""))
			if _pending_permissions.has(rid):
				_pending_permissions.erase(rid)
				permission_cancelled.emit(rid)
		"result":
			_on_result(msg)

func _is_main_thread(msg: Dictionary) -> bool:
	# Subagent traffic carries the id of the Task call that started it.
	return msg.get("parent_tool_use_id") == null

func _on_stream_event(msg: Dictionary) -> void:
	if _draining or _cancelled or not _is_main_thread(msg):
		return
	var ev = msg.get("event", {})
	if not ev is Dictionary:
		return
	if ev.get("type") == "content_block_delta":
		var delta = ev.get("delta", {})
		if delta is Dictionary and delta.get("type") == "text_delta":
			var text := str(delta.get("text", ""))
			if text.is_empty():
				return
			_delta_in_message = true
			_turn_text += text
			response_token.emit(text)

func _on_assistant(msg: Dictionary) -> void:
	if _draining or _cancelled or not _is_main_thread(msg):
		return
	var message = msg.get("message", {})
	if not message is Dictionary:
		return
	# The CLI reports API and sign-in failures as a "<synthetic>" assistant
	# message followed by an error result; the result becomes the error card.
	if str(message.get("model", "")) == "<synthetic>":
		return
	var content = message.get("content", [])
	if not content is Array:
		return
	for block in content:
		if not block is Dictionary:
			continue
		match str(block.get("type", "")):
			"text":
				# Without partial messages (older CLIs) the text only arrives here.
				if not _delta_in_message:
					var text := str(block.get("text", ""))
					if not text.is_empty():
						_turn_text += text
						response_token.emit(text)
			"tool_use":
				var input = block.get("input", {})
				tool_started.emit(str(block.get("id", "")), str(block.get("name", "")), input if input is Dictionary else {})
	_delta_in_message = false

func _on_user(msg: Dictionary) -> void:
	if _draining or not _is_main_thread(msg):
		return
	var message = msg.get("message", {})
	if not message is Dictionary:
		return
	var content = message.get("content", [])
	if not content is Array:
		return
	var results: Array = []
	for block in content:
		if block is Dictionary and block.get("type") == "tool_result":
			results.append(block)
	for block in results:
		var data = msg.get("tool_use_result") if results.size() == 1 else null
		tool_finished.emit(str(block.get("tool_use_id", "")), {
			"text": _tool_result_text(block.get("content")),
			"is_error": bool(block.get("is_error", false)),
			"data": data,
		})

static func _tool_result_text(c) -> String:
	if c is String:
		return c
	if c is Array:
		var parts := PackedStringArray()
		for part in c:
			if part is Dictionary and part.get("type") == "text":
				parts.append(str(part.get("text", "")))
		return "\n".join(parts)
	return ""

func _on_control_request(msg: Dictionary) -> void:
	var rid := str(msg.get("request_id", ""))
	var req = msg.get("request", {})
	if not req is Dictionary:
		return
	if req.get("subtype") == "can_use_tool":
		if _draining or _cancelled:
			_send_raw({"type": "control_response", "response": {"subtype": "success", "request_id": rid,
				"response": {"behavior": "deny", "message": "The turn was stopped."}}})
			return
		var input = req.get("input", {})
		var suggestions = req.get("permission_suggestions", [])
		var request := {
			"request_id": rid,
			"tool_name": str(req.get("tool_name", "")),
			"input": input if input is Dictionary else {},
			"suggestions": suggestions if suggestions is Array else [],
			"reason": str(req.get("decision_reason", "")),
			"title": str(req.get("title", "")),
			"can_remember": not bool(req.get("suppress_always_allow_rule", false)),
		}
		if req.has("tool_use_id"):
			request["tool_use_id"] = str(req["tool_use_id"])
		_pending_permissions[rid] = request
		permission_requested.emit(request)
	else:
		# Hooks, MCP bridges and the like: GodotAI does not register any.
		_send_raw({"type": "control_response", "response": {"subtype": "error", "request_id": rid,
			"error": "GodotAI does not handle %s requests." % str(req.get("subtype", "unknown"))}})

func _on_result(msg: Dictionary) -> void:
	if _draining:
		_draining = false
		_busy = false
		if _queued_content != "":
			var content := _queued_content
			_queued_content = ""
			_busy = true
			_cancelled = false
			_send_user(content)
		return
	_busy = false
	_clear_pending_permissions()
	if _cancelled:
		return
	var subtype := str(msg.get("subtype", ""))
	var is_error := bool(msg.get("is_error", false)) or subtype.begins_with("error")
	var result_text := str(msg.get("result", "")) if msg.get("result") is String else ""
	if is_error:
		var detail := result_text
		if detail.is_empty():
			var errs = msg.get("errors", [])
			if errs is Array and not errs.is_empty():
				detail = "\n".join(PackedStringArray(errs.map(func(e): return str(e))))
		if detail.is_empty():
			detail = "Claude Code stopped with %s." % (subtype if not subtype.is_empty() else "an error")
		response_error.emit(_friendly_error(detail))
		return
	var full := _turn_text if not _turn_text.is_empty() else result_text
	if _turn_text.is_empty() and not result_text.is_empty():
		response_token.emit(result_text)
	response_completed.emit(full)

# ── Helpers ──────────────────────────────────────────────────────────────────

func _send_control(request: Dictionary) -> void:
	_req_counter += 1
	_send_raw({"type": "control_request", "request_id": "godotai_%d" % _req_counter, "request": request})

func _send_raw(msg: Dictionary) -> void:
	if _proc and _proc.is_running():
		_proc.send(msg)

func _clear_pending_permissions() -> void:
	var ids := _pending_permissions.keys()
	_pending_permissions.clear()
	for rid in ids:
		permission_cancelled.emit(rid)

## Turn CLI error text into one actionable sentence for the error card.
static func _friendly_error(detail: String) -> String:
	var low := detail.to_lower()
	if low.contains("auth login") or low.contains("/login") or low.contains("not logged in") \
			or low.contains("not signed in") or low.contains("authentication") or low.contains("oauth token") \
			or low.contains("invalid api key") or low.contains("please run"):
		return "Claude Code is not signed in, or its sign-in expired. Open Settings → Claude Code and press Sign in (or run `claude auth login` in a terminal), then send your message again."
	return detail
