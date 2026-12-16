@tool
class_name TodoCard
extends PanelContainer

## The agent's task list (from its TodoWrite tool): done items struck through,
## the current item highlighted in the accent color, pending items plain.

var _todos: Array = []
var _font_size := 14
var _list: VBoxContainer
var _title: Label

static func create(todos: Array, font_size: int) -> TodoCard:
	var c := TodoCard.new()
	c._font_size = font_size
	c._build()
	c.set_todos(todos)
	return c

func get_todos() -> Array:
	return _todos.duplicate(true)

func _build() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	custom_minimum_size.x = 0
	mouse_filter = Control.MOUSE_FILTER_PASS
	add_theme_stylebox_override("panel", AIStyle.rounded(Color(0, 0, 0, 0), 8, 12, 8, AIStyle.border(), 1))
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	add_child(col)
	_title = AIStyle.label("Tasks", AIStyle.small_size(_font_size), AIStyle.muted())
	col.add_child(_title)
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 3)
	col.add_child(_list)

func set_todos(todos: Array) -> void:
	_todos = todos.duplicate(true)
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	var done := 0
	for t in _todos:
		if t is Dictionary and t.get("status") == "completed":
			done += 1
	_title.text = "Tasks  %d/%d" % [done, _todos.size()] if not _todos.is_empty() else "Tasks"
	var fs := maxi(10, _font_size - 2)
	for t in _todos:
		if not t is Dictionary:
			continue
		var status := str(t.get("status", "pending"))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var mark := AIStyle.label("", fs, AIStyle.muted())
		mark.custom_minimum_size.x = fs
		var text := RichTextLabel.new()
		text.bbcode_enabled = true
		text.fit_content = true
		text.scroll_active = false
		text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		text.custom_minimum_size.x = 0
		text.mouse_filter = Control.MOUSE_FILTER_PASS
		text.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
		text.add_theme_font_size_override("normal_font_size", fs)
		var label := str(t.get("content", "")).replace("[", "[lb]")
		match status:
			"completed":
				mark.text = "✓"
				mark.add_theme_color_override("font_color", AIStyle.success_color())
				text.add_theme_color_override("default_color", AIStyle.muted())
				text.text = "[s]%s[/s]" % label
			"in_progress":
				mark.text = "●"
				mark.add_theme_color_override("font_color", AIStyle.ACCENT)
				text.add_theme_color_override("default_color", AIStyle.text())
				var active := str(t.get("activeForm", "")).replace("[", "[lb]")
				text.text = active if not active.is_empty() else label
			_:
				mark.text = "○"
				text.add_theme_color_override("default_color", AIStyle.text().lerp(AIStyle.base(), 0.2))
				text.text = label
		row.add_child(mark)
		row.add_child(text)
		_list.add_child(row)
