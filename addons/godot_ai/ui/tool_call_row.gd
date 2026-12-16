@tool
class_name ToolCallRow
extends VBoxContainer

## One agent tool call in the transcript: "Read player.gd", "Edit player.gd +4 −1".
## A dot shows its state (grey running, green done, red failed). Clicking the
## header folds the details (diff, command output) open or closed.
## A permission prompt for the call is shown inside the row until answered.

const MAX_OUTPUT_LINES := 30
const MAX_SAVED_DIFF_ROWS := 300
const MAX_SAVED_TEXT := 4000

var tool_id := ""
var tool_name := ""
var _rec: Dictionary = {}  # see to_record()
var _font_size := 14
var _input: Dictionary = {}

var _dot: Panel
var _title: RichTextLabel
var _sub: Label
var _chevron: Label
var _prompt_slot: VBoxContainer
var _body: VBoxContainer
var _expanded := false

## A live row for a tool call that just started.
static func start(id: String, name: String, input: Dictionary, font_size: int) -> ToolCallRow:
	var row := ToolCallRow.new()
	row.tool_id = id
	row.tool_name = name
	row._input = input
	row._font_size = font_size
	var d := describe(name, input)
	row._rec = {"role": "tool", "tool": name, "verb": d.verb, "target": d.target,
		"sub": d.get("sub", ""), "status": "running", "meta": "", "diff": [], "output": ""}
	row._build()
	return row

## A finished row rebuilt from saved chat history.
static func from_record(rec: Dictionary, font_size: int) -> ToolCallRow:
	var row := ToolCallRow.new()
	row.tool_name = str(rec.get("tool", ""))
	row._rec = rec.duplicate(true)
	if row._rec.get("status") == "running":
		row._rec["status"] = "error"
		row._rec["sub"] = "Interrupted"
	row._font_size = font_size
	row._build()
	return row

## What gets stored in chat history for this row.
func to_record() -> Dictionary:
	var r := _rec.duplicate(true)
	var diff: Array = r.get("diff", [])
	if diff.size() > MAX_SAVED_DIFF_ROWS:
		r["diff"] = diff.slice(0, MAX_SAVED_DIFF_ROWS)
	r["output"] = str(r.get("output", "")).left(MAX_SAVED_TEXT)
	return r

func is_running() -> bool:
	return _rec.get("status") == "running"

## Update with the tool's result. result: {text, is_error, data}.
func finish(result: Dictionary) -> void:
	var is_error := bool(result.get("is_error", false))
	var text := str(result.get("text", ""))
	var data = result.get("data")
	_rec["status"] = "error" if is_error else "done"
	if is_error:
		var first := text.strip_edges().split("\n")[0] if not text.strip_edges().is_empty() else "Failed"
		if text.contains("declined this in the GodotAI panel") or text.contains("user doesn't want") or text.contains("rejected"):
			first = "Rejected"
		_rec["sub"] = first.left(160)
		_rec["output"] = text if first != "Rejected" else ""
	else:
		_apply_success(text, data)
	_refresh()

func _apply_success(text: String, data) -> void:
	match tool_name:
		"Read":
			var n := 0
			if data is Dictionary and data.get("file") is Dictionary:
				n = int(data["file"].get("numLines", 0))
			if n == 0:
				n = text.count("\n") + (1 if not text.is_empty() else 0)
			_rec["sub"] = "%d lines" % n
		"Edit", "MultiEdit", "Write":
			var rows: Array = []
			if data is Dictionary and data.has("structuredPatch"):
				rows = LineDiff.from_structured_patch(data["structuredPatch"])
			if rows.is_empty():
				rows = _preview_rows()
			if tool_name == "Write" and data is Dictionary and data.get("type") == "create":
				_rec["verb"] = "Create"
			_rec["diff"] = rows
			var c := LineDiff.count(rows)
			_rec["meta"] = "+%d −%d" % [c.x, c.y]
			_rec["sub"] = ""
			_expanded = true
			_reload_in_editor()
		"Bash", "PowerShell":
			_rec["output"] = text
			var lines := text.strip_edges().count("\n") + (1 if not text.strip_edges().is_empty() else 0)
			_rec["sub"] = "No output" if lines == 0 else "%d line%s of output" % [lines, "" if lines == 1 else "s"]
		"Grep", "Glob":
			_rec["output"] = text
			var hits := text.strip_edges().count("\n") + (1 if not text.strip_edges().is_empty() else 0)
			_rec["sub"] = "No matches" if hits == 0 else "%d result%s" % [hits, "" if hits == 1 else "s"]
		_:
			_rec["output"] = text
			_rec["sub"] = text.strip_edges().split("\n")[0].left(120) if not text.strip_edges().is_empty() else ""

## Diff rows predicted from the call's input (used for permission previews and
## as a fallback when the CLI sends no structured patch).
func _preview_rows() -> Array:
	var path := str(_input.get("file_path", ""))
	match tool_name:
		"Edit":
			return LineDiff.preview_edit(path, str(_input.get("old_string", "")), str(_input.get("new_string", "")), bool(_input.get("replace_all", false)))
		"Write":
			return LineDiff.preview_write(path, str(_input.get("content", "")))
		"MultiEdit":
			var rows: Array = []
			var edits = _input.get("edits", [])
			if edits is Array:
				for e in edits:
					if e is Dictionary:
						if not rows.is_empty():
							rows.append({"kind": "gap", "no": 0, "text": ""})
						rows.append_array(LineDiff.preview_edit(path, str(e.get("old_string", "")), str(e.get("new_string", ""))))
			return rows
	return []

## Godot only notices outside edits when it regains focus; ask it now so the
## script editor and FileSystem dock show Claude's change right away.
func _reload_in_editor() -> void:
	if not Engine.is_editor_hint():
		return
	var fs := EditorInterface.get_resource_filesystem()
	if fs:
		fs.scan()
	var se := EditorInterface.get_script_editor()
	if se:
		if se.has_method("reload_open_files"):
			se.call("reload_open_files")
		else:
			se.notification(NOTIFICATION_APPLICATION_FOCUS_IN)

## Slot where the chat panel puts a PermissionCard for this call.
func prompt_slot() -> VBoxContainer:
	return _prompt_slot

func update_font_size(fs: int) -> void:
	_font_size = fs
	_refresh()

# ── Describing tool calls ────────────────────────────────────────────────────

## {verb, target, sub?} for the header line.
static func describe(name: String, input: Dictionary) -> Dictionary:
	match name:
		"Read":
			return {"verb": "Read", "target": rel_path(str(input.get("file_path", "")))}
		"Edit", "MultiEdit":
			return {"verb": "Edit", "target": rel_path(str(input.get("file_path", "")))}
		"Write":
			var p := str(input.get("file_path", ""))
			return {"verb": "Write" if FileAccess.file_exists(p) else "Create", "target": rel_path(p)}
		"NotebookEdit":
			return {"verb": "Edit", "target": rel_path(str(input.get("notebook_path", "")))}
		"Bash", "PowerShell":
			var cmd := str(input.get("command", "")).strip_edges().split("\n")[0]
			return {"verb": "Run", "target": cmd.left(120), "sub": str(input.get("description", ""))}
		"Grep":
			var where := str(input.get("path", input.get("glob", "")))
			return {"verb": "Search", "target": str(input.get("pattern", "")), "sub": rel_path(where) if not where.is_empty() else ""}
		"Glob":
			return {"verb": "Find files", "target": str(input.get("pattern", ""))}
		"WebFetch":
			return {"verb": "Fetch", "target": str(input.get("url", ""))}
		"WebSearch":
			return {"verb": "Web search", "target": str(input.get("query", ""))}
		"Task", "Agent":
			return {"verb": "Agent", "target": str(input.get("description", "")), "sub": str(input.get("subagent_type", ""))}
		"ExitPlanMode":
			return {"verb": "Plan ready", "target": ""}
		"Skill":
			return {"verb": "Skill", "target": str(input.get("skill", ""))}
	# MCP tools are named mcp__server__tool.
	var verb := name
	if name.begins_with("mcp__"):
		var parts := name.split("__")
		verb = parts[parts.size() - 1]
	var target := ""
	for k in input:
		if input[k] is String and not str(input[k]).is_empty():
			target = str(input[k]).split("\n")[0].left(80)
			break
	return {"verb": verb, "target": target}

## Path relative to the project root when it is inside it (res:// style).
static func rel_path(path: String) -> String:
	if path.is_empty():
		return ""
	var p := path.replace("\\", "/")
	var root := ProjectSettings.globalize_path("res://").replace("\\", "/")
	if not root.ends_with("/"):
		root += "/"
	var case_insensitive := OS.get_name() == "Windows" or OS.get_name() == "macOS"
	if (p.to_lower().begins_with(root.to_lower()) if case_insensitive else p.begins_with(root)):
		return p.substr(root.length())
	return p

# ── Building ─────────────────────────────────────────────────────────────────

func _build() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_minimum_size.x = 0
	mouse_filter = Control.MOUSE_FILTER_PASS
	add_theme_constant_override("separation", 6)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(row)

	var gutter := MarginContainer.new()
	gutter.add_theme_constant_override("margin_top", maxi(4, int(_font_size * 0.45)))
	gutter.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	gutter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dot = AIStyle.dot(AIStyle.muted()) as Panel
	gutter.add_child(_dot)
	row.add_child(gutter)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 2)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.custom_minimum_size.x = 0
	col.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 4)
	head.mouse_filter = Control.MOUSE_FILTER_STOP
	head.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	head.gui_input.connect(_on_head_input)
	col.add_child(head)

	_title = RichTextLabel.new()
	_title.bbcode_enabled = true
	_title.fit_content = true
	_title.scroll_active = false
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.custom_minimum_size.x = 0
	_title.mouse_filter = Control.MOUSE_FILTER_PASS
	_title.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	var mono := AIStyle.code_font()
	if mono:
		_title.add_theme_font_override("mono_font", mono)
	head.add_child(_title)

	_chevron = AIStyle.label("", AIStyle.small_size(_font_size), AIStyle.muted())
	_chevron.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	head.add_child(_chevron)

	_sub = AIStyle.label("", AIStyle.small_size(_font_size), AIStyle.muted())
	_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_sub.custom_minimum_size.x = 0
	col.add_child(_sub)

	_prompt_slot = VBoxContainer.new()
	_prompt_slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(_prompt_slot)

	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", 4)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.custom_minimum_size.x = 0
	col.add_child(_body)

	if not (_rec.get("diff", []) as Array).is_empty():
		_expanded = true
	_refresh()

func _has_details() -> bool:
	return not (_rec.get("diff", []) as Array).is_empty() or not str(_rec.get("output", "")).strip_edges().is_empty()

func _on_head_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and _has_details():
		_expanded = not _expanded
		_refresh()
		accept_event()

func _refresh() -> void:
	if _title == null:
		return
	var status := str(_rec.get("status", "running"))
	var dot_color := AIStyle.muted()
	if status == "done":
		dot_color = AIStyle.success_color()
	elif status == "error":
		dot_color = AIStyle.error_color()
	_dot.add_theme_stylebox_override("panel", AIStyle.rounded(dot_color, 7))

	var fs := _font_size
	for key in ["normal_font_size", "bold_font_size", "mono_font_size"]:
		_title.add_theme_font_size_override(key, fs)
	_title.add_theme_color_override("default_color", AIStyle.text())
	var t := "[b]%s[/b]" % _esc(str(_rec.get("verb", "")))
	var target := str(_rec.get("target", ""))
	if not target.is_empty():
		t += " [color=#%s][code]%s[/code][/color]" % [AIStyle.text().lerp(AIStyle.base(), 0.15).to_html(false), _esc(target)]
	var meta := str(_rec.get("meta", ""))
	if not meta.is_empty():
		var parts := meta.split(" ")
		t += "  [font_size=%d][color=#%s]%s[/color] [color=#%s]%s[/color][/font_size]" % [
			AIStyle.small_size(fs), AIStyle.success_color().to_html(false), parts[0],
			AIStyle.error_color().to_html(false), parts[1] if parts.size() > 1 else ""]
	_title.text = t

	var sub := str(_rec.get("sub", ""))
	_sub.text = sub
	_sub.visible = not sub.is_empty()
	_sub.add_theme_font_size_override("font_size", AIStyle.small_size(fs))
	_sub.add_theme_color_override("font_color", AIStyle.error_color() if status == "error" else AIStyle.muted())

	_chevron.text = ("▾" if _expanded else "▸") if _has_details() else ""
	_chevron.add_theme_font_size_override("font_size", AIStyle.small_size(fs))

	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()
	_body.visible = _expanded and _has_details()
	if not _body.visible:
		return
	var diff: Array = _rec.get("diff", [])
	if not diff.is_empty():
		_body.add_child(DiffView.create(diff, fs))
	var output := str(_rec.get("output", "")).strip_edges()
	if not output.is_empty():
		var lines := output.split("\n")
		var shown := "\n".join(lines.slice(0, MAX_OUTPUT_LINES))
		if lines.size() > MAX_OUTPUT_LINES:
			shown += "\n… %d more lines" % (lines.size() - MAX_OUTPUT_LINES)
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", AIStyle.rounded(AIStyle.sunken(), 8, 10, 6, AIStyle.border(), 1))
		panel.clip_contents = true
		var l := AIStyle.label(shown, maxi(10, fs - 3), AIStyle.error_color() if status == "error" else AIStyle.muted(), true)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = 0
		panel.add_child(l)
		_body.add_child(panel)

static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")
