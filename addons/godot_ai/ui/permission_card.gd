@tool
class_name PermissionCard
extends PanelContainer

## Claude Code asks before it runs a tool that needs permission. The card shows
## what it wants to do (a diff for file edits, the command for shell calls)
## with Yes / Yes, don't ask again / No. Edits read Accept / Reject instead.

signal decided(request_id: String, decision: String)  # "allow" | "always" | "deny"

const EDIT_TOOLS := ["Edit", "MultiEdit", "Write", "NotebookEdit"]

var request_id := ""
var _req: Dictionary = {}
var _font_size := 14
var _answered := false

static func create(request: Dictionary, font_size: int) -> PermissionCard:
	var c := PermissionCard.new()
	c._req = request
	c.request_id = str(request.get("request_id", ""))
	c._font_size = font_size
	c._build()
	return c

func is_edit() -> bool:
	return str(_req.get("tool_name", "")) in EDIT_TOOLS

func _build() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_minimum_size.x = 0
	mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := AIStyle.surface().lerp(AIStyle.ACCENT, 0.06)
	add_theme_stylebox_override("panel", AIStyle.rounded(bg, 10, 12, 10, AIStyle.ACCENT, 1))

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	add_child(col)

	var tool := str(_req.get("tool_name", ""))
	var input: Dictionary = _req.get("input", {})
	var question := RichTextLabel.new()
	question.bbcode_enabled = true
	question.fit_content = true
	question.scroll_active = false
	question.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	question.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	question.custom_minimum_size.x = 0
	question.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	for key in ["normal_font_size", "bold_font_size", "mono_font_size"]:
		question.add_theme_font_size_override(key, _font_size)
	question.add_theme_color_override("default_color", AIStyle.text())
	var mono := AIStyle.code_font()
	if mono:
		question.add_theme_font_override("mono_font", mono)
	question.text = _question_bbcode(tool, input)
	col.add_child(question)

	var reason := _strip_ansi(str(_req.get("reason", ""))).strip_edges()
	if not reason.is_empty():
		var r := AIStyle.label(reason, AIStyle.small_size(_font_size), AIStyle.muted())
		r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		r.custom_minimum_size.x = 0
		col.add_child(r)

	var preview := _preview(tool, input)
	if preview:
		col.add_child(preview)

	var buttons := HFlowContainer.new()
	buttons.add_theme_constant_override("h_separation", 6)
	buttons.add_theme_constant_override("v_separation", 6)
	col.add_child(buttons)
	var edit := tool in EDIT_TOOLS
	buttons.add_child(_button("Accept" if edit else "Yes", true, "allow"))
	var suggestions: Array = _req.get("suggestions", [])
	if bool(_req.get("can_remember", true)) and not suggestions.is_empty():
		var always_text := "Accept all edits" if edit and _suggests_accept_edits(suggestions) else "Yes, don't ask again"
		var b := _button(always_text, false, "always")
		b.tooltip_text = _describe_suggestions(suggestions)
		buttons.add_child(b)
	buttons.add_child(_button("Reject" if edit else "No", false, "deny"))

func _question_bbcode(tool: String, input: Dictionary) -> String:
	var d := ToolCallRow.describe(tool, input)
	var target := _esc(str(d.get("target", "")))
	match tool:
		"Edit", "MultiEdit", "NotebookEdit":
			return "Make this edit to [code]%s[/code]?" % target
		"Write":
			return ("Create [code]%s[/code]?" if d.verb == "Create" else "Overwrite [code]%s[/code]?") % target
		"Bash", "PowerShell":
			return "Run this command?"
		"WebFetch":
			return "Fetch [code]%s[/code]?" % target
		"WebSearch":
			return "Search the web for [code]%s[/code]?" % target
		"ExitPlanMode":
			return "Claude has a plan. Start working on it?"
	var title := _esc(str(_req.get("title", "")))
	if not title.is_empty():
		return title
	return "Allow Claude to use [b]%s[/b]%s?" % [_esc(str(d.verb)), (" on [code]%s[/code]" % target) if not target.is_empty() else ""]

func _preview(tool: String, input: Dictionary) -> Control:
	var rows: Array = []
	match tool:
		"Edit":
			rows = LineDiff.preview_edit(str(input.get("file_path", "")), str(input.get("old_string", "")), str(input.get("new_string", "")), bool(input.get("replace_all", false)))
		"MultiEdit":
			var edits = input.get("edits", [])
			if edits is Array:
				for e in edits:
					if e is Dictionary:
						if not rows.is_empty():
							rows.append({"kind": "gap", "no": 0, "text": ""})
						rows.append_array(LineDiff.preview_edit(str(input.get("file_path", "")), str(e.get("old_string", "")), str(e.get("new_string", ""))))
		"Write":
			rows = LineDiff.preview_write(str(input.get("file_path", "")), str(input.get("content", "")))
		"Bash", "PowerShell":
			var cmd := str(input.get("command", ""))
			var desc := str(input.get("description", ""))
			return _code_box(cmd, desc)
		"ExitPlanMode":
			return _code_box(str(input.get("plan", "")), "", false)
		"Read", "Glob", "Grep", "WebSearch", "WebFetch":
			return null
		_:
			if input.is_empty():
				return null
			return _code_box(JSON.stringify(input, "  ").left(1200), "")
	if rows.is_empty():
		return null
	return DiffView.create(rows, _font_size)

func _code_box(text: String, caption: String, mono: bool = true) -> Control:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	if not caption.is_empty():
		var c := AIStyle.label(caption, AIStyle.small_size(_font_size), AIStyle.muted())
		c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		c.custom_minimum_size.x = 0
		col.add_child(c)
	var panel := PanelContainer.new()
	panel.clip_contents = true
	panel.add_theme_stylebox_override("panel", AIStyle.rounded(AIStyle.sunken(), 8, 10, 6, AIStyle.border(), 1))
	var l := AIStyle.label(text.strip_edges(), maxi(10, _font_size - 2), AIStyle.text(), mono)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size.x = 0
	panel.add_child(l)
	col.add_child(panel)
	return col

func _button(text: String, primary: bool, decision: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size.y = 28
	b.add_theme_font_size_override("font_size", maxi(10, _font_size - 2))
	if primary:
		for state in ["normal", "hover", "pressed"]:
			var c := AIStyle.ACCENT
			if state == "hover":
				c = c.lightened(0.1)
			elif state == "pressed":
				c = c.darkened(0.1)
			b.add_theme_stylebox_override(state, AIStyle.rounded(c, 6, 12, 4))
		for key in ["font_color", "font_hover_color", "font_pressed_color"]:
			b.add_theme_color_override(key, AIStyle.ACCENT_TEXT)
	else:
		b.add_theme_stylebox_override("normal", AIStyle.rounded(AIStyle.base(), 6, 10, 4, AIStyle.border_strong(), 1))
		b.add_theme_stylebox_override("hover", AIStyle.rounded(AIStyle.surface(), 6, 10, 4, AIStyle.border_strong(), 1))
		b.add_theme_stylebox_override("pressed", AIStyle.rounded(AIStyle.border(), 6, 10, 4, AIStyle.border_strong(), 1))
		b.add_theme_color_override("font_color", AIStyle.text())
	b.pressed.connect(_answer.bind(decision))
	return b

func _answer(decision: String) -> void:
	if _answered:
		return
	_answered = true
	decided.emit(request_id, decision)

static func _suggests_accept_edits(suggestions: Array) -> bool:
	for s in suggestions:
		if s is Dictionary and s.get("type") == "setMode" and s.get("mode") == "acceptEdits":
			return true
	return false

## Tooltip for "don't ask again": what rule the CLI will remember.
static func _describe_suggestions(suggestions: Array) -> String:
	var parts := PackedStringArray()
	for s in suggestions:
		if not s is Dictionary:
			continue
		match str(s.get("type", "")):
			"setMode":
				parts.append("Switch to %s for this session" % ("Edit automatically" if s.get("mode") == "acceptEdits" else str(s.get("mode"))))
			"addRules":
				for r in s.get("rules", []):
					if r is Dictionary:
						var rule := str(r.get("toolName", ""))
						if r.get("ruleContent"):
							rule += "(%s)" % str(r.get("ruleContent"))
						parts.append("Allow %s (%s)" % [rule, str(s.get("destination", "session"))])
			"addDirectories":
				parts.append("Allow access to " + ", ".join(PackedStringArray(s.get("directories", []))))
	return "\n".join(parts)

static func _strip_ansi(s: String) -> String:
	var re := RegEx.new()
	re.compile("\\x1b\\[[0-9;]*[A-Za-z]")
	return re.sub(s, "", true)

static func _esc(s: String) -> String:
	return s.replace("[", "[lb]")
