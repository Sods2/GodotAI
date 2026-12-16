@tool
class_name DiffView
extends PanelContainer

## Compact inline diff: line number gutter, red removed rows, green added rows.
## Rows come from LineDiff. Long diffs show the first rows and a "Show more" button.

const INITIAL_ROWS := 40

var _rows: Array = []
var _font_size := 14
var _list: VBoxContainer
var _more_btn: Button

static func create(rows: Array, font_size: int) -> DiffView:
	var v := DiffView.new()
	v._rows = rows
	v._font_size = font_size
	v._build()
	return v

func _build() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	clip_contents = true
	custom_minimum_size.x = 0
	mouse_filter = Control.MOUSE_FILTER_PASS
	add_theme_stylebox_override("panel", AIStyle.rounded(AIStyle.sunken(), 8, 0, 5, AIStyle.border(), 1))
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 0)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_list)
	var max_no := 1
	for r in _rows:
		max_no = maxi(max_no, int(r.get("no", 0)))
	var gutter_chars := str(max_no).length() + 2
	var shown := mini(_rows.size(), INITIAL_ROWS)
	for i in shown:
		_list.add_child(_make_row(_rows[i], gutter_chars))
	if _rows.size() > shown:
		_more_btn = Button.new()
		_more_btn.flat = true
		_more_btn.focus_mode = Control.FOCUS_NONE
		_more_btn.text = "Show %d more lines" % (_rows.size() - shown)
		_more_btn.add_theme_font_size_override("font_size", _code_size())
		_more_btn.add_theme_color_override("font_color", AIStyle.muted())
		_more_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_more_btn.pressed.connect(func():
			_more_btn.queue_free()
			for i in range(shown, _rows.size()):
				_list.add_child(_make_row(_rows[i], gutter_chars))
		)
		_list.add_child(_more_btn)

func _code_size() -> int:
	return maxi(10, _font_size - 3)

func _make_row(r: Dictionary, gutter_chars: int) -> Control:
	var kind: String = r.get("kind", " ")
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	var bg := Color(0, 0, 0, 0)
	var fg := AIStyle.muted()
	var sign := " "
	if kind == "+":
		bg = AIStyle.diff_add_bg()
		fg = AIStyle.diff_add_fg()
		sign = "+"
	elif kind == "-":
		bg = AIStyle.diff_del_bg()
		fg = AIStyle.diff_del_fg()
		sign = "-"
	panel.add_theme_stylebox_override("panel", AIStyle.rounded(bg, 0, 8, 0))
	var text: String
	if kind == "gap":
		text = " ".repeat(gutter_chars) + "⋯"
	else:
		var no := str(int(r.get("no", 0)))
		text = sign + no.lpad(gutter_chars - 1) + "  " + str(r.get("text", "")).replace("\t", "    ")
	var l := AIStyle.label(text, _code_size(), fg, true)
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = 0
	l.tooltip_text = str(r.get("text", ""))
	panel.add_child(l)
	return panel
