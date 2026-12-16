@tool
class_name CodeBlock
extends PanelContainer

## Displays a code block with syntax highlighting and icon buttons for Copy and
## Insert at Cursor.
## Used inside MessageDisplay to render fenced code blocks from AI responses.

signal insert_requested(code: String)

var _code: String = ""
var _language: String = ""
var _font_size: int = 18
var _code_label: TextEdit
var _lang_label: Label
var _copy_btn: Button
var _insert_btn: Button

func _ready() -> void:
	_build_ui()

## Store the code text and apply syntax highlighting for the given language.
## Safe to call before or after _build_ui(); highlighter is applied once the
## TextEdit exists (either here or at the end of _build_ui).
func set_code(code: String, language: String = "") -> void:
	_code = code
	_language = language
	if _code_label:
		_code_label.text = code
		_apply_highlighter(language)
	if _lang_label:
		_lang_label.text = language if not language.is_empty() else "code"

func set_font_size(font_size: int) -> void:
	_font_size = font_size
	_apply_font_size()

func _build_ui() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clip_contents = true
	custom_minimum_size.x = 0

	# Outer panel: rounded, bordered, recessed
	add_theme_stylebox_override("panel",
		AIStyle.rounded(AIStyle.sunken(), 8, 0, 0, AIStyle.border(), 1))

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", 0)
	add_child(vbox)

	# Header strip: PanelContainer so the StyleBoxFlat is actually rendered.
	var header_panel := PanelContainer.new()
	var header_style := AIStyle.rounded(AIStyle.code_header(), 0, 0, 0)
	header_style.corner_radius_top_left = 7
	header_style.corner_radius_top_right = 7
	header_style.content_margin_left = 10
	header_style.content_margin_right = 4
	header_style.content_margin_top = 2
	header_style.content_margin_bottom = 2
	header_style.border_color = AIStyle.border()
	header_style.border_width_bottom = 1
	header_panel.add_theme_stylebox_override("panel", header_style)
	header_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_child(header_panel)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 2)
	header_panel.add_child(header)

	_lang_label = Label.new()
	_lang_label.text = _language if not _language.is_empty() else "code"
	_lang_label.add_theme_color_override("font_color", AIStyle.muted())
	_lang_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lang_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_lang_label.clip_text = true
	_lang_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header.add_child(_lang_label)

	_copy_btn = AIStyle.icon_button("ActionCopy", "Copy code", "Copy")
	_copy_btn.pressed.connect(_on_copy)
	header.add_child(_copy_btn)

	_insert_btn = AIStyle.icon_button("MoveDown", "Insert at cursor", "Insert")
	if _insert_btn.icon:
		_insert_btn.text = "Insert"
	_insert_btn.pressed.connect(_on_insert)
	header.add_child(_insert_btn)

	# Wrap so long lines don't force the dock wider than ~190px
	_code_label = TextEdit.new()
	_code_label.text = _code
	_code_label.editable = false
	_code_label.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_code_label.scroll_fit_content_height = true
	_code_label.custom_minimum_size = Vector2(0, 40)
	_code_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_code_label.add_theme_color_override("background_color", Color(0, 0, 0, 0))
	_code_label.add_theme_stylebox_override("normal", AIStyle.rounded(Color(0, 0, 0, 0), 0, 10, 8))
	_code_label.add_theme_stylebox_override("read_only", AIStyle.rounded(Color(0, 0, 0, 0), 0, 10, 8))
	_code_label.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_code_label.add_theme_color_override("font_readonly_color", AIStyle.text())
	_code_label.add_theme_constant_override("line_spacing", 3)
	var mono := AIStyle.code_font()
	if mono:
		_code_label.add_theme_font_override("font", mono)
	vbox.add_child(_code_label)

	_apply_highlighter(_language)
	_apply_font_size()

## Apply syntax highlighting. Only GDScript is fully supported; unknown
## languages fall back to no highlighting (plain text).
func _apply_highlighter(language: String) -> void:
	if _code_label == null:
		return
	if language.to_lower() in ["gdscript", "gd"]:
		var h := CodeHighlighter.new()
		_setup_gdscript_highlighter(h)
		_code_label.syntax_highlighter = h
	else:
		_code_label.syntax_highlighter = null

func _setup_gdscript_highlighter(h: CodeHighlighter) -> void:
	h.number_color = Color(0.70, 0.80, 0.55)
	h.symbol_color = Color(0.75, 0.75, 0.75)
	h.function_color = Color(0.60, 0.85, 0.70)
	h.member_variable_color = Color(0.80, 0.70, 0.60)

	var keyword_color := Color(0.56, 0.75, 0.98)
	for kw in ["func", "var", "const", "if", "elif", "else", "for", "while", "return",
			"class", "class_name", "extends", "signal", "await", "pass", "break", "continue",
			"true", "false", "null", "self", "super", "static", "enum", "match",
			"not", "and", "or", "in", "is", "as", "preload", "load", "assert",
			"breakpoint", "yield", "master", "puppet", "remote", "remotesync",
			"sync", "master_sync", "puppet_sync", "void", "PI", "TAU", "INF", "NAN"]:
		h.add_keyword_color(kw, keyword_color)

	var type_color := Color(0.55, 0.90, 0.90)
	for t in ["int", "float", "bool", "String", "StringName", "NodePath", "Array",
			"Dictionary", "PackedStringArray", "PackedByteArray", "PackedInt32Array",
			"PackedFloat32Array", "PackedVector2Array", "PackedVector3Array",
			"PackedColorArray", "Vector2", "Vector2i", "Vector3", "Vector3i",
			"Vector4", "Vector4i", "Color", "Rect2", "Rect2i", "Transform2D",
			"Transform3D", "Basis", "Quaternion", "AABB", "Plane", "Projection",
			"RID", "Callable", "Signal", "Variant", "Object", "Node", "Node2D",
			"Node3D", "Control", "Resource", "RefCounted"]:
		h.add_keyword_color(t, type_color)

	var annotation_color := Color(0.85, 0.65, 0.30)
	for ann in ["@tool", "@export", "@export_range", "@export_enum", "@export_file",
			"@export_dir", "@export_multiline", "@export_group", "@export_subgroup",
			"@export_category", "@onready", "@warning_ignore", "@icon", "@static_unload",
			"@rpc", "@abstractmethod"]:
		h.add_keyword_color(ann, annotation_color)

	# Comments and strings (regions). Triple-quote before single-quote so
	# multiline strings are not split into three one-character regions.
	h.add_color_region("#", "", Color(0.50, 0.55, 0.50), true)
	h.add_color_region('"""', '"""', Color(0.90, 0.70, 0.55))
	h.add_color_region("\"", "\"", Color(0.90, 0.70, 0.55))
	h.add_color_region("'", "'", Color(0.90, 0.70, 0.55))

func _apply_font_size() -> void:
	# Chrome is a step smaller than prose; code a touch smaller still, like an editor.
	var small := maxi(10, _font_size - 3)
	if _lang_label:
		_lang_label.add_theme_font_size_override("font_size", small)
	if _copy_btn:
		_copy_btn.add_theme_font_size_override("font_size", small)
	if _insert_btn:
		_insert_btn.add_theme_font_size_override("font_size", small)
	if _code_label:
		_code_label.add_theme_font_size_override("font_size", maxi(10, _font_size - 2))

func _on_copy() -> void:
	DisplayServer.clipboard_set(_code)

func _on_insert() -> void:
	insert_requested.emit(_code)
