@tool
class_name MessageDisplay
extends VBoxContainer

## Renders a single chat message: user turns as a bordered card, assistant
## turns as plain text beside an accent dot.
## Streaming lifecycle: create_assistant_placeholder() creates an empty bubble,
## append_token() adds raw text as it arrives, finish_streaming() re-renders
## the accumulated text through MarkdownParser for proper formatting.

signal insert_code_requested(code: String)

enum Role { USER, ASSISTANT }

var _role: Role = Role.USER
var _full_text: String = ""
var _is_streaming: bool = false
var _font_size: int = 18

# For streaming: the current trailing RichTextLabel being updated
var _streaming_label: RichTextLabel = null
var _streaming_text: String = ""
# Assistant messages put their segments in this column, right of the accent dot.
var _content: VBoxContainer = null
var _is_error: bool = false

func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Do not clip — that cut user bubbles mid-word after the narrow-dock pass.
	clip_contents = false
	custom_minimum_size.x = 0
	mouse_filter = Control.MOUSE_FILTER_PASS
	add_theme_constant_override("separation", 4)

## Factory: create and populate a user message card.
static func create_user_message(text: String, font_size: int = 18) -> MessageDisplay:
	var msg := MessageDisplay.new()
	msg._role = Role.USER
	msg._font_size = font_size
	msg._build_user_message(text)
	return msg

## Factory: create an empty assistant message for streaming. Tokens will be
## appended via append_token(); call finish_streaming() when done.
static func create_assistant_placeholder(font_size: int = 18) -> MessageDisplay:
	var msg := MessageDisplay.new()
	msg._role = Role.ASSISTANT
	msg._font_size = font_size
	msg._is_streaming = true
	msg._streaming_text = ""
	msg._build_assistant_shell()
	msg._streaming_label = msg._make_rich_label()
	msg._content.add_child(msg._streaming_label)
	return msg

## Factory: render a completed assistant message from saved history.
## Bypasses the streaming path — goes straight through MarkdownParser.
static func create_assistant_message(text: String, font_size: int = 18) -> MessageDisplay:
	var msg := MessageDisplay.new()
	msg._role = Role.ASSISTANT
	msg._font_size = font_size
	msg._full_text = text
	msg._build_assistant_shell()
	msg._render_assistant_message(text)
	return msg

## Factory: an error card in the assistant's slot. Shows a short title, the
## readable message and a hint; "Copy details" copies the raw error.
## Not stored in history (the chat panel treats it as ephemeral).
static func create_error_message(raw_error: String, font_size: int = 18) -> MessageDisplay:
	var msg := MessageDisplay.new()
	msg._role = Role.ASSISTANT
	msg._font_size = font_size
	msg._is_error = true
	msg._full_text = raw_error
	msg._build_assistant_shell(AIStyle.error_color())
	msg._build_error_card(AIErrorFormat.describe(raw_error))
	return msg

## Append a raw token during streaming. Uses to_bbcode() for lightweight
## formatting without full markdown parsing on every token.
func append_token(token: String) -> void:
	_streaming_text += token
	if _streaming_label:
		_streaming_label.text = MarkdownParser.to_bbcode(_streaming_text)

## The message's markdown text (also while it is still streaming).
func get_text() -> String:
	return _streaming_text if _is_streaming else _full_text

## End streaming: discard the raw BBCode label and re-render the full text
## through MarkdownParser.parse() which extracts code blocks into CodeBlock widgets.
func finish_streaming() -> void:
	_is_streaming = false
	_full_text = _streaming_text

	# Clear the content column before full re-render.
	# Free immediately — queue_free left ghosts that survived a following Clear.
	while _content.get_child_count() > 0:
		var child := _content.get_child(0)
		_content.remove_child(child)
		child.free()
	_streaming_label = null

	_render_assistant_message(_full_text)

## User turn: a rounded, bordered card with no role header.
func _build_user_message(text: String) -> void:
	_full_text = text
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel",
		AIStyle.rounded(AIStyle.surface(), 10, 12, 9, AIStyle.border(), 1))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.clip_contents = false
	# Let drag events reach the RichTextLabel for selection.
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(panel)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(row)

	var label := _make_rich_label()
	label.text = _escape_bbcode(text)
	# Keep full user text visible; wrap instead of clipping.
	label.clip_contents = false
	row.add_child(label)

	var copy_btn := AIStyle.icon_button("ActionCopy", "Copy message", "Copy")
	copy_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	copy_btn.modulate.a = 0.6
	copy_btn.pressed.connect(_on_copy_message)
	row.add_child(copy_btn)

## Assistant turn: an accent dot in the gutter, then plain flowing content.
func _build_assistant_shell(dot_color: Color = AIStyle.ACCENT) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(row)

	# Center the dot on the first text line.
	var gutter := MarginContainer.new()
	gutter.add_theme_constant_override("margin_top", maxi(4, int(_font_size * 0.45)))
	gutter.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	gutter.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gutter.add_child(AIStyle.dot(dot_color))
	row.add_child(gutter)

	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 8)
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_content.custom_minimum_size.x = 0
	_content.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_content)

func _build_error_card(info: Dictionary) -> void:
	var err_color := AIStyle.error_color()
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", AIStyle.rounded(
		AIStyle.surface().lerp(err_color, 0.08), 10, 12, 10, err_color.darkened(0.15), 1))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	_content.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	col.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(col)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	col.add_child(head)
	var warn := AIStyle.icon("StatusError")
	if warn:
		var tr := TextureRect.new()
		tr.texture = warn
		tr.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
		tr.modulate = err_color
		head.add_child(tr)
	var title := Label.new()
	title.text = info.get("title", "Error")
	title.add_theme_color_override("font_color", err_color.lightened(0.15) if AIStyle.is_dark() else err_color.darkened(0.2))
	title.add_theme_font_size_override("font_size", _font_size)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	head.add_child(title)
	var copy_btn := AIStyle.icon_button("ActionCopy", "Copy error details", "Copy")
	copy_btn.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	copy_btn.pressed.connect(_on_copy_message)
	head.add_child(copy_btn)

	var detail := _make_rich_label()
	detail.text = _escape_bbcode(info.get("detail", ""))
	col.add_child(detail)

	var hint: String = info.get("hint", "")
	if not hint.is_empty():
		var hint_label := _make_rich_label()
		hint_label.text = MarkdownParser.to_bbcode(hint).strip_edges()
		hint_label.add_theme_color_override("default_color", AIStyle.muted())
		col.add_child(hint_label)

## Walk the Segment array from MarkdownParser and create a RichTextLabel for
## prose segments or a CodeBlock widget for fenced code segments.
func _render_assistant_message(text: String) -> void:
	var segments := MarkdownParser.parse(text)
	for segment in segments:
		if segment.is_code_block:
			var block := CodeBlock.new()
			block.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			block.set_font_size(_font_size)
			block.set_code(segment.content, segment.language)
			block.insert_requested.connect(insert_code_requested.emit)
			_content.add_child(block)
		else:
			if not segment.content.strip_edges().is_empty():
				var label := _make_rich_label()
				label.text = segment.content.strip_edges()
				_content.add_child(label)
	_content.add_child(_make_footer())

## Muted action row under a finished assistant message.
func _make_footer() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var copy_btn := AIStyle.icon_button("ActionCopy", "Copy message", "Copy")
	copy_btn.pressed.connect(_on_copy_message)
	row.add_child(copy_btn)
	return row

func _on_copy_message() -> void:
	var text := _full_text
	if text.is_empty() and _is_streaming:
		text = _streaming_text
	if text.is_empty():
		return
	DisplayServer.clipboard_set(text)

func _make_rich_label() -> RichTextLabel:
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.fit_content = true
	label.scroll_active = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# Default RichTextLabel is not selectable — only code blocks (TextEdit) were copyable.
	label.selection_enabled = true
	label.context_menu_enabled = true
	label.shortcut_keys_enabled = true
	label.focus_mode = Control.FOCUS_CLICK
	label.mouse_filter = Control.MOUSE_FILTER_STOP
	label.add_theme_font_size_override("normal_font_size", _font_size)
	# Without these, [b]/[i]/[code] spans fall back to the theme's smaller default size.
	for key in ["bold_font_size", "italics_font_size", "bold_italics_font_size", "mono_font_size"]:
		label.add_theme_font_size_override(key, _font_size)
	label.add_theme_color_override("default_color", AIStyle.text())
	var mono := AIStyle.code_font()
	if mono:
		label.add_theme_font_override("mono_font", mono)
	label.add_theme_constant_override("line_separation", maxi(2, int(_font_size * 0.25)))
	label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	return label

## Propagate font size to all existing child controls (labels, code blocks),
## not just future ones, so settings changes are visible immediately.
func update_font_size(new_size: int) -> void:
	_font_size = new_size
	_apply_font_size_to_children(self, new_size)
	if _streaming_label and is_instance_valid(_streaming_label):
		for key in ["normal_font_size", "bold_font_size", "italics_font_size", "bold_italics_font_size", "mono_font_size"]:
			_streaming_label.add_theme_font_size_override(key, new_size)

func _apply_font_size_to_children(node: Node, new_size: int) -> void:
	for child in node.get_children():
		if child is CodeBlock:
			child.set_font_size(new_size)
		elif child is Label:
			child.add_theme_font_size_override("font_size", new_size)
		elif child is RichTextLabel:
			for key in ["normal_font_size", "bold_font_size", "italics_font_size", "bold_italics_font_size", "mono_font_size"]:
				child.add_theme_font_size_override(key, new_size)
		elif child is TextEdit:
			child.add_theme_font_size_override("font_size", new_size)
		elif child is Button and child.icon == null:
			child.add_theme_font_size_override("font_size", new_size)
		# Recurse into containers so nested code-block widgets are reached
		if child.get_child_count() > 0 and not (child is CodeBlock):
			_apply_font_size_to_children(child, new_size)

## Escape BBCode brackets so user/assistant text can't inject markup
## (e.g. "[color=red]") into the RichTextLabel.
func _escape_bbcode(text: String) -> String:
	return text.replace("[", "[lb]")
