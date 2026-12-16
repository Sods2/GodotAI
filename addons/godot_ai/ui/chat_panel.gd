@tool
class_name ChatPanel
extends Control

## Main chat panel shown in the Godot editor right dock.
## Contains: slim header (title, new chat, settings), scrollable message
##           history, and a rounded input box holding the context chip,
##           provider/model picker and a combined Send/Stop button.

signal settings_saved(settings: AISettings)

const HISTORY_DIR := "user://godot_ai_history"
const NEW_CHAT_TITLE := "New chat"
const PROVIDER_LABELS := ["Claude Code", "Anthropic API", "OpenAI", "OpenRouter", "Local"]  # same order as ProviderManager.PROVIDER_KEYS
const MODE_KEYS: Array[String] = ["default", "acceptEdits", "plan"]
const MODE_LABELS: Array[String] = ["Ask before edits", "Edit automatically", "Plan mode"]
const MODE_SHORT_LABELS: Array[String] = ["Ask", "Auto", "Plan"]
const MODE_ICONS: Array[String] = ["Edit", "Play", "FileList"]
const _MENU_PROVIDER_BASE := 1000  # popup ids >= this select a provider; lower ids are model indices

var _provider_manager: ProviderManager = null
var _settings: AISettings = null
var _settings_dialog: AISettingsDialog = null

# Chat state
var _messages: Array = []  # Array of {role, content}
var _current_assistant_display: MessageDisplay = null
var _is_waiting: bool = false
var _stream_gen: int = 0  # bumped on cancel/clear so late provider signals are ignored
var _accept_gen: int = -1  # generation id currently allowed to update the UI
var _suppress_transport_errors := false  # set on Cancel/Clear; cleared on next send
var _hints_sent: bool = false  # GDScript hints included only on first message per conversation
var _welcome_label: Label = null

# Agent state (Claude Code): tool rows by tool id, the turn's todo card,
# open permission cards by request id.
var _tool_rows: Dictionary = {}          # tool_id -> ToolCallRow
var _tool_records: Dictionary = {}       # tool_id -> history entry (Dictionary, shared with _messages)
var _todo_card: TodoCard = null
var _todo_record: Dictionary = {}
var _permission_cards: Dictionary = {}   # request_id -> PermissionCard
var _turn_had_output := false

# Thinking indicator
var _thinking_timer: Timer = null
var _thinking_label: Label = null
var _thinking_dot_count: int = 0
var _thinking_started_ms: int = 0

# UI nodes
var _message_list: VBoxContainer
var _scroll_container: ScrollContainer
var _input_field: TextEdit
var _send_button: Button  # doubles as Stop while waiting
var _model_menu: MenuButton
var _menu_models: PackedStringArray = []
var _status_label: Label
var _title_label: Label
var _hint_label: Label
var _context_chip: Button
var _input_box: PanelContainer
var _list_margin: MarginContainer
var _ctrl_row: HBoxContainer
var _mode_menu: MenuButton
var _mode_idx := 0

## Inject dependencies after construction. Separate from _ready() because
## _ready() fires before the caller has connected providers and settings.
func setup(provider_manager: ProviderManager, settings: AISettings) -> void:
	_provider_manager = provider_manager
	_settings = settings

	_provider_manager.response_token.connect(_on_token)
	_provider_manager.response_completed.connect(_on_completed)
	_provider_manager.response_error.connect(_on_error)
	_provider_manager.models_updated.connect(_on_provider_models_updated)
	_provider_manager.models_fetch_failed.connect(_on_models_fetch_failed)
	_provider_manager.tool_started.connect(_on_tool_started)
	_provider_manager.tool_finished.connect(_on_tool_finished)
	_provider_manager.permission_requested.connect(_on_permission_requested)
	_provider_manager.permission_cancelled.connect(_on_permission_cancelled)
	_provider_manager.permission_mode_changed.connect(_on_permission_mode_changed)
	var cc := _provider_manager.get_provider("claude_code")
	if cc and cc.has_signal("session_changed"):
		cc.session_changed.connect(_on_claude_session_changed)

	# Auto-fetch local models — local is always "configured" (just needs an endpoint URL).
	var local_provider := _provider_manager.get_provider("local")
	if local_provider and local_provider.is_configured() and not local_provider.has_cached_models():
		local_provider.fetch_models()

	_refresh_provider_ui()

func _ready() -> void:
	_build_ui()
	_refresh_provider_ui()
	_load_history()

func _build_ui() -> void:
	# UI built in code (no .tscn) for simpler plugin distribution — no scene loader needed.
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# No min width — default docks are ~190px; a min size makes the dock scroll instead of shrink.
	custom_minimum_size = Vector2(0, 0)
	clip_contents = true

	var vbox := VBoxContainer.new()
	vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	vbox.add_theme_constant_override("separation", 0)
	add_child(vbox)

	# --- Header: one slim row (title, new chat, settings) ---
	var header_panel := PanelContainer.new()
	var header_style := AIStyle.rounded(Color(0, 0, 0, 0), 0, 0, 0)
	header_style.content_margin_left = 12
	header_style.content_margin_right = 6
	header_style.content_margin_top = 4
	header_style.content_margin_bottom = 4
	header_style.border_color = AIStyle.border()
	header_style.border_width_bottom = 1
	header_panel.add_theme_stylebox_override("panel", header_style)
	vbox.add_child(header_panel)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 2)
	header_panel.add_child(header)

	_title_label = Label.new()
	_title_label.text = NEW_CHAT_TITLE
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title_label.clip_text = true
	_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title_label.custom_minimum_size.x = 0
	header.add_child(_title_label)

	var new_chat_btn := AIStyle.icon_button("Add", "New chat (clears this conversation)", "New")
	new_chat_btn.pressed.connect(_on_clear_pressed)
	header.add_child(new_chat_btn)

	var settings_btn := AIStyle.icon_button("Tools", "Settings", "Settings")
	settings_btn.pressed.connect(_on_settings_pressed)
	header.add_child(settings_btn)

	# Status line: hidden unless there is something to say.
	_status_label = Label.new()
	_status_label.text = ""
	_status_label.visible = false
	_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_label.clip_text = true
	_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_label.add_theme_color_override("font_color", AIStyle.muted())
	_status_label.add_theme_stylebox_override("normal", AIStyle.rounded(Color(0, 0, 0, 0), 0, 12, 2))
	vbox.add_child(_status_label)

	# --- Message history ---
	_scroll_container = ScrollContainer.new()
	_scroll_container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll_container.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll_container.clip_contents = true
	# Prefer text drag-select over accidental vertical scroll on short drags.
	_scroll_container.scroll_deadzone = 32
	vbox.add_child(_scroll_container)

	var list_margin := MarginContainer.new()
	list_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_margin.add_theme_constant_override("margin_left", 12)
	list_margin.add_theme_constant_override("margin_right", 12)
	list_margin.add_theme_constant_override("margin_top", 14)
	list_margin.add_theme_constant_override("margin_bottom", 14)
	_scroll_container.add_child(list_margin)
	_list_margin = list_margin

	_message_list = VBoxContainer.new()
	_message_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_message_list.custom_minimum_size.x = 0
	_message_list.add_theme_constant_override("separation", 16)
	list_margin.add_child(_message_list)
	_scroll_container.resized.connect(_sync_message_list_width)
	resized.connect(_sync_message_list_width)
	# Defer once so the first layout has a real width before bubbles measure.
	call_deferred("_sync_message_list_width")

	_add_welcome_label()

	# --- Input: one rounded box holding the text field and a control row ---
	var input_margin := MarginContainer.new()
	input_margin.add_theme_constant_override("margin_left", 10)
	input_margin.add_theme_constant_override("margin_right", 10)
	input_margin.add_theme_constant_override("margin_top", 4)
	input_margin.add_theme_constant_override("margin_bottom", 8)
	vbox.add_child(input_margin)

	var input_outer := VBoxContainer.new()
	input_outer.add_theme_constant_override("separation", 4)
	input_margin.add_child(input_outer)

	_input_box = PanelContainer.new()
	_input_box.add_theme_stylebox_override("panel", _input_box_style(false))
	input_outer.add_child(_input_box)

	var input_col := VBoxContainer.new()
	input_col.add_theme_constant_override("separation", 6)
	_input_box.add_child(input_col)

	_input_field = TextEdit.new()
	_input_field.placeholder_text = "Ask GodotAI…"
	_input_field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_input_field.scroll_fit_content_height = false
	_input_field.custom_minimum_size = Vector2(0, 36)
	_input_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input_field.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var clear_box := AIStyle.rounded(Color(0, 0, 0, 0), 0, 2, 0)
	_input_field.add_theme_stylebox_override("normal", clear_box)
	_input_field.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_input_field.add_theme_stylebox_override("read_only", clear_box)
	_input_field.add_theme_color_override("background_color", Color(0, 0, 0, 0))
	_input_field.gui_input.connect(_on_input_gui_input)
	_input_field.text_changed.connect(_on_input_text_changed)
	_input_field.focus_entered.connect(_on_input_focus_changed.bind(true))
	_input_field.focus_exited.connect(_on_input_focus_changed.bind(false))
	input_col.add_child(_input_field)

	var ctrl_row := HBoxContainer.new()
	ctrl_row.add_theme_constant_override("separation", 4)
	input_col.add_child(ctrl_row)
	_ctrl_row = ctrl_row
	ctrl_row.resized.connect(_layout_ctrl_row)

	# Active-script chip: shows which file is sent as context.
	_context_chip = Button.new()
	_context_chip.focus_mode = Control.FOCUS_NONE
	_context_chip.icon = AIStyle.icon("Script")
	_context_chip.clip_text = true
	_context_chip.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_context_chip.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_context_chip.tooltip_text = "The open script is sent as context with each message"
	_context_chip.mouse_filter = Control.MOUSE_FILTER_PASS
	_context_chip.add_theme_stylebox_override("normal",
		AIStyle.rounded(AIStyle.base(), 6, 8, 2, AIStyle.border(), 1))
	_context_chip.add_theme_stylebox_override("hover",
		AIStyle.rounded(AIStyle.base(), 6, 8, 2, AIStyle.border(), 1))
	_context_chip.add_theme_stylebox_override("pressed",
		AIStyle.rounded(AIStyle.base(), 6, 8, 2, AIStyle.border(), 1))
	_context_chip.add_theme_color_override("font_color", AIStyle.muted())
	_context_chip.add_theme_color_override("font_hover_color", AIStyle.muted())
	_context_chip.add_theme_color_override("icon_normal_color", AIStyle.muted())
	_context_chip.visible = false
	ctrl_row.add_child(_context_chip)

	# Permission mode (Claude Code only): ask before edits / edit automatically / plan.
	_mode_menu = MenuButton.new()
	_mode_menu.flat = false
	_mode_menu.focus_mode = Control.FOCUS_NONE
	_mode_menu.clip_text = true
	_mode_menu.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_mode_menu.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_mode_menu.tooltip_text = "How Claude handles file edits"
	for state in ["normal", "hover", "pressed"]:
		_mode_menu.add_theme_stylebox_override(state,
			AIStyle.rounded(AIStyle.base() if state != "hover" else AIStyle.surface(), 6, 8, 2, AIStyle.border(), 1))
	_mode_menu.add_theme_color_override("font_color", AIStyle.muted())
	_mode_menu.add_theme_color_override("font_hover_color", AIStyle.text())
	_mode_menu.add_theme_color_override("icon_normal_color", AIStyle.muted())
	var mode_popup := _mode_menu.get_popup()
	for i in MODE_KEYS.size():
		mode_popup.add_radio_check_item(MODE_LABELS[i], i)
	mode_popup.id_pressed.connect(_on_mode_menu_id_pressed)
	_mode_menu.visible = false
	ctrl_row.add_child(_mode_menu)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.custom_minimum_size.x = 0
	ctrl_row.add_child(spacer)

	# Provider + model picker in one quiet chip.
	_model_menu = MenuButton.new()
	_model_menu.flat = true
	_model_menu.focus_mode = Control.FOCUS_NONE
	_model_menu.clip_text = true
	_model_menu.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_model_menu.size_flags_horizontal = Control.SIZE_SHRINK_END
	_model_menu.tooltip_text = "Provider and model"
	_model_menu.icon = AIStyle.icon("GuiDropdown")
	_model_menu.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_model_menu.add_theme_color_override("font_color", AIStyle.muted())
	_model_menu.add_theme_color_override("font_hover_color", AIStyle.text())
	_model_menu.add_theme_color_override("icon_normal_color", AIStyle.muted())
	_model_menu.add_theme_stylebox_override("hover", AIStyle.rounded(AIStyle.base(), 5, 6, 2))
	_model_menu.add_theme_stylebox_override("normal", AIStyle.rounded(Color(0, 0, 0, 0), 5, 6, 2))
	_model_menu.about_to_popup.connect(_rebuild_model_menu)
	_model_menu.get_popup().id_pressed.connect(_on_model_menu_id_pressed)
	ctrl_row.add_child(_model_menu)

	# Send / Stop share one accent button.
	_send_button = Button.new()
	_send_button.focus_mode = Control.FOCUS_NONE
	_send_button.custom_minimum_size = Vector2(28, 28)
	_send_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_send_button.expand_icon = false
	for state in ["normal", "hover", "pressed", "disabled"]:
		var c := AIStyle.ACCENT
		if state == "hover":
			c = AIStyle.ACCENT.lightened(0.1)
		elif state == "pressed":
			c = AIStyle.ACCENT.darkened(0.1)
		elif state == "disabled":
			c = AIStyle.ACCENT.darkened(0.45)
		_send_button.add_theme_stylebox_override(state, AIStyle.rounded(c, 8, 6, 6))
	for key in ["icon_normal_color", "icon_hover_color", "icon_pressed_color", "font_color", "font_hover_color", "font_pressed_color"]:
		_send_button.add_theme_color_override(key, AIStyle.ACCENT_TEXT)
	_send_button.pressed.connect(_on_send_or_stop_pressed)
	ctrl_row.add_child(_send_button)

	_hint_label = Label.new()
	_hint_label.add_theme_color_override("font_color", AIStyle.muted())
	_hint_label.clip_text = true
	_hint_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hint_label.custom_minimum_size.x = 0
	input_outer.add_child(_hint_label)

	_apply_chrome_font_sizes()
	_update_send_button()
	_update_hint_label()
	_connect_script_editor()

## Chips clip their text, so give each a min width that fits its text but never
## more than the row can spare. Keeps narrow docks (~190px) from being forced wider.
func _layout_ctrl_row() -> void:
	if not _ctrl_row or not _send_button:
		return
	var sep := _ctrl_row.get_theme_constant("separation")
	var avail := _ctrl_row.size.x - _send_button.get_combined_minimum_size().x - sep * 4
	avail = maxf(avail, 0.0)
	if _mode_menu and _mode_menu.visible:
		# Long labels when they fit beside the model chip, short ones in narrow docks.
		var model_nat := _natural_width(_model_menu)
		_mode_menu.text = MODE_LABELS[_mode_idx]
		if _natural_width(_mode_menu) + model_nat > avail:
			_mode_menu.text = MODE_SHORT_LABELS[_mode_idx]
		var mode_w := minf(_natural_width(_mode_menu), avail - minf(model_nat, avail * 0.5))
		_mode_menu.custom_minimum_size.x = maxf(mode_w, 0.0)
		avail = maxf(avail - mode_w, 0.0)
	var model_w := minf(_natural_width(_model_menu), avail * (0.5 if _context_chip.visible else 1.0))
	_model_menu.custom_minimum_size.x = model_w
	if _context_chip.visible:
		_context_chip.custom_minimum_size.x = minf(_natural_width(_context_chip), avail - model_w)

func _natural_width(b: Button) -> float:
	if b == null:
		return 0.0
	var font := b.get_theme_font("font")
	var fs := b.get_theme_font_size("font_size")
	var w := font.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x if font else 0.0
	if b.icon:
		w += b.icon.get_width() + b.get_theme_constant("h_separation")
	var sb := b.get_theme_stylebox("normal")
	if sb:
		w += sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT)
	return ceilf(w) + 6.0

func _input_box_style(focused: bool) -> StyleBoxFlat:
	var border := AIStyle.border_strong() if not focused else AIStyle.ACCENT.darkened(0.15)
	return AIStyle.rounded(AIStyle.surface(), 12, 10, 8, border, 1)

func _on_input_focus_changed(focused: bool) -> void:
	if _input_box:
		_input_box.add_theme_stylebox_override("panel", _input_box_style(focused))

func _add_welcome_label() -> void:
	_welcome_label = Label.new()
	_welcome_label.text = "Ask about the open script or scene.\nEnter to send, Shift+Enter for a new line."
	_welcome_label.add_theme_color_override("font_color", AIStyle.muted())
	_welcome_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_welcome_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	_welcome_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_message_list.add_child(_welcome_label)

## Size the panel chrome (title, chips, hints) relative to the message font size.
func _apply_chrome_font_sizes() -> void:
	var fs := _get_editor_font_size()
	var small := maxi(10, fs - 4)
	if _title_label:
		_title_label.add_theme_font_size_override("font_size", maxi(11, fs - 2))
	if _status_label:
		_status_label.add_theme_font_size_override("font_size", small)
	if _hint_label:
		_hint_label.add_theme_font_size_override("font_size", small)
	if _context_chip:
		_context_chip.add_theme_font_size_override("font_size", small)
	if _model_menu:
		_model_menu.add_theme_font_size_override("font_size", small)
	if _mode_menu:
		_mode_menu.add_theme_font_size_override("font_size", small)
	_layout_ctrl_row.call_deferred()
	if _input_field:
		_input_field.add_theme_font_size_override("font_size", fs)

## Keep the header title in sync with the conversation (first user message).
func _update_title() -> void:
	if not _title_label:
		return
	var title := NEW_CHAT_TITLE
	for m in _messages:
		if m.get("role") == "user":
			title = String(m.get("content", "")).strip_edges().replace("\n", " ")
			break
	if title.length() > 80:
		title = title.substr(0, 80) + "…"
	_title_label.text = title
	_title_label.tooltip_text = title

func _update_hint_label() -> void:
	if not _hint_label:
		return
	var custom := _settings.shortcut_send_message if _settings else "Ctrl+Enter"
	var hint := "Enter to send · Shift+Enter for a new line"
	if not custom.is_empty() and custom != "Enter" and custom != "Ctrl+Enter":
		hint += " · %s also sends" % custom
	_hint_label.text = hint

func _update_send_button() -> void:
	if not _send_button:
		return
	if _is_waiting:
		var stop_icon := AIStyle.icon("Stop")
		_send_button.icon = stop_icon
		_send_button.text = "" if stop_icon else "Stop"
		_send_button.tooltip_text = "Stop"
		_send_button.disabled = false
	else:
		var send_icon := AIStyle.icon("ArrowUp")
		_send_button.icon = send_icon
		_send_button.text = "" if send_icon else "Send"
		_send_button.tooltip_text = "Send"
		_send_button.disabled = _input_field == null or _input_field.text.strip_edges().is_empty()

func _on_send_or_stop_pressed() -> void:
	if _is_waiting:
		_on_cancel_pressed()
	else:
		_on_send_pressed()

# --- Active script chip ---

func _connect_script_editor() -> void:
	if not Engine.is_editor_hint():
		return
	var se := EditorInterface.get_script_editor()
	if se and not se.editor_script_changed.is_connected(_on_editor_script_changed):
		se.editor_script_changed.connect(_on_editor_script_changed)
	if se:
		_on_editor_script_changed(se.get_current_script())

func _on_editor_script_changed(script: Script) -> void:
	if not _context_chip:
		return
	if script == null or script.resource_path.is_empty():
		_context_chip.visible = false
		_layout_ctrl_row.call_deferred()
		return
	_context_chip.text = script.resource_path.get_file()
	_context_chip.tooltip_text = "%s is sent as context with each message" % script.resource_path
	_context_chip.visible = true
	_layout_ctrl_row.call_deferred()

func _sync_message_list_width() -> void:
	if _scroll_container == null or _message_list == null:
		return
	# Measure the panel, not the scroll container: the list's own minimum width
	# props the scroll container open, so measuring it could never shrink again
	# when the dock is narrowed.
	var w := size.x
	var vbar := _scroll_container.get_v_scroll_bar()
	if vbar and vbar.visible:
		w -= vbar.size.x
	# Floor at 1 so fit_content RichTextLabels get a real wrap width.
	# The margin container owns the side padding; the list fills what is left.
	if _list_margin:
		_list_margin.custom_minimum_size.x = maxf(w, 1.0)
		_list_margin.size.x = _list_margin.custom_minimum_size.x

## Save history and disconnect provider signals to avoid dangling references.
## Also frees the settings dialog since it's not part of the scene tree hierarchy.
func _exit_tree() -> void:
	_save_history()
	_stop_thinking_indicator()
	if Engine.is_editor_hint():
		var se := EditorInterface.get_script_editor()
		if se and se.editor_script_changed.is_connected(_on_editor_script_changed):
			se.editor_script_changed.disconnect(_on_editor_script_changed)
	if _provider_manager:
		if _provider_manager.response_token.is_connected(_on_token):
			_provider_manager.response_token.disconnect(_on_token)
		if _provider_manager.response_completed.is_connected(_on_completed):
			_provider_manager.response_completed.disconnect(_on_completed)
		if _provider_manager.response_error.is_connected(_on_error):
			_provider_manager.response_error.disconnect(_on_error)
		if _provider_manager.models_updated.is_connected(_on_provider_models_updated):
			_provider_manager.models_updated.disconnect(_on_provider_models_updated)
		if _provider_manager.models_fetch_failed.is_connected(_on_models_fetch_failed):
			_provider_manager.models_fetch_failed.disconnect(_on_models_fetch_failed)
		for pair in [[_provider_manager.tool_started, _on_tool_started],
				[_provider_manager.tool_finished, _on_tool_finished],
				[_provider_manager.permission_requested, _on_permission_requested],
				[_provider_manager.permission_cancelled, _on_permission_cancelled],
				[_provider_manager.permission_mode_changed, _on_permission_mode_changed]]:
			if (pair[0] as Signal).is_connected(pair[1]):
				(pair[0] as Signal).disconnect(pair[1])
		var cc := _provider_manager.get_provider("claude_code")
		if cc and cc.has_signal("session_changed") and cc.session_changed.is_connected(_on_claude_session_changed):
			cc.session_changed.disconnect(_on_claude_session_changed)
	if _settings_dialog:
		_settings_dialog.queue_free()
		_settings_dialog = null

# --- Editor font size ---

func _get_editor_font_size() -> int:
	return _settings.font_size if _settings else 18

# --- Thinking indicator ---

func _start_thinking_indicator() -> void:
	_stop_thinking_indicator()
	_thinking_dot_count = 0
	_thinking_started_ms = Time.get_ticks_msec()
	_thinking_label = Label.new()
	_thinking_label.text = "* Thinking"
	_thinking_label.add_theme_color_override("font_color", AIStyle.ACCENT)
	_thinking_label.add_theme_font_size_override("font_size", maxi(10, _get_editor_font_size() - 2))
	_message_list.add_child(_thinking_label)

	if not _thinking_timer:
		_thinking_timer = Timer.new()
		_thinking_timer.wait_time = 0.4
		_thinking_timer.timeout.connect(_on_thinking_tick)
		add_child(_thinking_timer)
	_thinking_timer.start()
	_scroll_to_bottom()

func _stop_thinking_indicator() -> void:
	if _thinking_timer:
		_thinking_timer.stop()
	if _thinking_label and is_instance_valid(_thinking_label):
		_thinking_label.queue_free()
		_thinking_label = null

func _on_thinking_tick() -> void:
	_thinking_dot_count = (_thinking_dot_count + 1) % 4
	if _thinking_label and is_instance_valid(_thinking_label):
		var spinner: String = ["*", "+", "x", "+"][_thinking_dot_count]
		var secs := int((Time.get_ticks_msec() - _thinking_started_ms) / 1000)
		var elapsed := "  %ds" % secs if secs >= 1 else ""
		_thinking_label.text = "%s Thinking%s%s" % [spinner, ".".repeat(_thinking_dot_count), elapsed]

# --- Message layout ---

func _add_message_to_list(display: MessageDisplay, role: MessageDisplay.Role) -> void:
	var wrapper := HBoxContainer.new()
	wrapper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_message_list.add_child(wrapper)

	display.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrapper.add_child(display)

# --- Input ---

func _on_input_gui_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var key := event as InputEventKey
		var is_enter := key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER
		# Plain Enter sends; Shift+Enter falls through to TextEdit for a new line.
		var plain_enter := is_enter and not (key.shift_pressed or key.alt_pressed)
		var parsed := AISettings.parse_shortcut(_settings.shortcut_send_message if _settings else "Ctrl+Enter")
		if plain_enter or AISettings.matches_event(key, parsed):
			_on_send_pressed()
			_input_field.accept_event()

func _on_input_text_changed() -> void:
	# Cap growth so a large Ctrl+Shift+/ paste cannot cover the conversation.
	var line_height := maxi(_input_field.get_line_height(), 1)
	var max_by_panel := 6
	if size.y > 0:
		max_by_panel = maxi(2, int((size.y / 3.0) / float(line_height)))
	var max_lines := mini(6, max_by_panel)
	var line_count := _input_field.get_line_count()
	var clamped := clampi(line_count, 2, max_lines)
	_input_field.scroll_fit_content_height = false
	_input_field.custom_minimum_size.y = line_height * clamped
	# Also clamp the current size so the control cannot keep a taller layout
	if _input_field.size.y > _input_field.custom_minimum_size.y:
		_input_field.size.y = _input_field.custom_minimum_size.y
	_update_send_button()

func _on_send_pressed() -> void:
	var text := _input_field.text.strip_edges()
	if text.is_empty() or _is_waiting:
		return
	_input_field.text = ""
	_input_field.custom_minimum_size.y = 36
	_send_message(text)
	_update_send_button()

## Orchestrate sending a user message: display it, build context with GDScript hints
## (only on the first message to avoid redundant token cost), and forward to provider.
func _send_message(user_text: String) -> void:
	if not _provider_manager:
		return

	# Remove welcome label on first message
	if _welcome_label:
		_welcome_label.queue_free()
		_welcome_label = null

	# Display user message
	var user_display := MessageDisplay.create_user_message(user_text, _get_editor_font_size())
	_add_message_to_list(user_display, MessageDisplay.Role.USER)

	# Add to conversation history
	_messages.append({"role": "user", "content": user_text})
	_update_title()
	_turn_had_output = false
	_todo_card = null
	_todo_record = {}

	# Show animated thinking indicator in message area
	_start_thinking_indicator()

	_stream_gen += 1
	_accept_gen = _stream_gen
	_suppress_transport_errors = false
	_set_waiting(true)
	_scroll_to_bottom()

	# Build context and send — include GDScript hints only on the first message.
	# Agent providers read files themselves, so they get a short pointer instead.
	var system_prompt: String
	if _is_agent_provider():
		system_prompt = ContextBuilder.build_agent_context()
	else:
		system_prompt = ContextBuilder.build_system_prompt(not _hints_sent)

	_provider_manager.send_message(_messages_for_provider(), system_prompt)

## Chat history as plain {role, content} turns for chat providers: agent rows
## (tool calls, todo lists) are dropped and consecutive assistant segments merged.
func _messages_for_provider() -> Array:
	var out: Array = []
	for m in _messages:
		var role: String = m.get("role", "")
		if role != "user" and role != "assistant":
			continue
		var content: String = m.get("content", "")
		if not out.is_empty() and out.back().role == role:
			out.back().content += "\n\n" + content
		else:
			out.append({"role": role, "content": content})
	return out

func _is_agent_provider() -> bool:
	if not _provider_manager:
		return false
	var p := _provider_manager.get_active_provider()
	return p != null and p.supports_agent()

## Lazily create the assistant placeholder on the first token so that empty
## responses (e.g. immediate errors) leave no orphan bubble in the UI.
func _on_token(token: String) -> void:
	if not _is_waiting or _accept_gen != _stream_gen:
		return
	if _current_assistant_display == null:
		# First token: stop thinking indicator and create assistant placeholder
		_stop_thinking_indicator()
		_current_assistant_display = MessageDisplay.create_assistant_placeholder(_get_editor_font_size())
		_current_assistant_display.insert_code_requested.connect(_on_insert_code)
		_add_message_to_list(_current_assistant_display, MessageDisplay.Role.ASSISTANT)
		_turn_had_output = true
	_current_assistant_display.append_token(token)
	_scroll_to_bottom()

## Finalize streaming: re-render through MarkdownParser, append to history,
## persist to disk, and re-enable the input field.
func _on_completed(full_text: String) -> void:
	if not _is_waiting or _accept_gen != _stream_gen:
		return
	_stop_thinking_indicator()
	if _current_assistant_display:
		_finish_assistant_segment()
	elif not _turn_had_output and not full_text.is_empty():
		var display := MessageDisplay.create_assistant_message(full_text, _get_editor_font_size())
		display.insert_code_requested.connect(_on_insert_code)
		_add_message_to_list(display, MessageDisplay.Role.ASSISTANT)
		_messages.append({"role": "assistant", "content": full_text})
	_mark_running_rows_stopped()
	_save_history()
	_hints_sent = true
	_set_waiting(false)
	_scroll_to_bottom()

## Handle provider errors. Rolls back the user message from history if the
## provider never responded, so the next send starts from a clean state.
func _on_error(error: String) -> void:
	if _suppress_transport_errors or not _is_waiting or _accept_gen != _stream_gen:
		return
	_stop_thinking_indicator()
	_close_permission_cards()
	_mark_running_rows_stopped()
	if _current_assistant_display:
		# Keep whatever streamed so far, then show the error card under it.
		if _turn_had_output and _is_agent_provider():
			_finish_assistant_segment()
		else:
			_current_assistant_display.finish_streaming()
			_current_assistant_display = null
	var error_display := MessageDisplay.create_error_message(error, _get_editor_font_size())
	_add_message_to_list(error_display, MessageDisplay.Role.ASSISTANT)
	# Remove the pending user message from history AND the UI bubble, and put
	# its text back in the input so it can be resent after fixing the problem.
	if not _messages.is_empty() and _messages.back().get("role") == "user":
		var unsent: String = _messages.pop_back().get("content", "")
		if _input_field and _input_field.text.strip_edges().is_empty():
			_input_field.text = unsent
			_on_input_text_changed()
		_remove_last_user_bubble()
	elif _turn_had_output and _is_agent_provider():
		_save_history()  # the agent got partway: keep its transcript
	else:
		_remove_last_user_bubble()
	_update_title()
	_set_waiting(false)
	_scroll_to_bottom()

## Stop the active stream and roll back any partial state: finishes the
## assistant bubble (if any) and removes the unanswered user message.
func _on_cancel_pressed() -> void:
	var agent_kept_output := _is_agent_provider() and _turn_had_output
	_abort_active_stream()
	_close_permission_cards()
	if agent_kept_output:
		# The agent may already have changed files: keep the transcript of this
		# turn (and the user's message) instead of rolling it back.
		if _current_assistant_display:
			_finish_assistant_segment()
		_mark_running_rows_stopped()
		_save_history()
		_scroll_to_bottom()
		return
	_drop_pending_send_ui()
	# If a connect-phase failure already painted an error assistant before Cancel
	# ran, drop that too (error assistants are never stored in _messages).
	_remove_trailing_ephemeral_assistant()
	_scroll_to_bottom()

func _on_clear_pressed() -> void:
	# Invalidate + stop waiting BEFORE cancel so late tokens cannot recreate UI.
	_abort_active_stream()
	_current_assistant_display = null
	_messages.clear()
	_clear_message_widgets()
	_reset_agent_state()
	if _provider_manager:
		var cc := _provider_manager.get_provider("claude_code")
		if cc:
			cc.reset_session()
	_hints_sent = false
	_set_status("")
	_delete_history()
	_add_welcome_label()
	_update_title()

## Stop accepting stream UI updates, flip out of waiting, and cancel the provider.
## Order matters: bump gen + clear waiting + suppress errors first so in-flight
## connect failures (common when Cancel hits during CONNECTING) are ignored.
func _abort_active_stream() -> void:
	_stream_gen += 1
	_accept_gen = -1
	_suppress_transport_errors = true
	_set_waiting(false)
	_stop_thinking_indicator()
	if _provider_manager:
		_provider_manager.cancel()

## Drop the in-flight user bubble and any partial assistant from this send.
## Independent of _messages so Cancel still cleans UI if an error already popped history.
func _drop_pending_send_ui() -> void:
	if _current_assistant_display and is_instance_valid(_current_assistant_display):
		var wrapper := _current_assistant_display.get_parent()
		if wrapper:
			_message_list.remove_child(wrapper)
			wrapper.free()
		else:
			_current_assistant_display.free()
	_current_assistant_display = null
	if not _messages.is_empty() and _messages.back().get("role") == "user":
		_messages.pop_back()
	_remove_last_user_bubble()

func _remove_trailing_ephemeral_assistant() -> void:
	# Assistants only land in _messages on successful completion. A trailing
	# assistant UI node with no matching history entry is ephemeral (error / ghost).
	var history_assistants := 0
	for m in _messages:
		if m.get("role") == "assistant":
			history_assistants += 1
	while _message_list.get_child_count() > 0:
		var ui_assistants := 0
		for wrapper in _message_list.get_children():
			for child in wrapper.get_children():
				if child is MessageDisplay and child._role == MessageDisplay.Role.ASSISTANT:
					ui_assistants += 1
		if ui_assistants <= history_assistants:
			break
		var last: Node = _message_list.get_child(_message_list.get_child_count() - 1)
		var is_assistant := false
		for child in last.get_children():
			if child is MessageDisplay and child._role == MessageDisplay.Role.ASSISTANT:
				is_assistant = true
				break
		if not is_assistant:
			break
		_message_list.remove_child(last)
		last.free()

## Immediately free every message-list child so a following Clear cannot race
## with deferred queue_free from finish_streaming / cancel.
func _clear_message_widgets() -> void:
	while _message_list.get_child_count() > 0:
		var child: Node = _message_list.get_child(0)
		_message_list.remove_child(child)
		child.free()
	_welcome_label = null
	_thinking_label = null
	_reset_agent_state()

func _remove_last_user_bubble() -> void:
	for i in range(_message_list.get_child_count() - 1, -1, -1):
		var wrapper: Node = _message_list.get_child(i)
		for child in wrapper.get_children():
			if child is MessageDisplay and child._role == MessageDisplay.Role.USER:
				_message_list.remove_child(wrapper)
				wrapper.free()
				return

func _on_settings_pressed() -> void:
	if not _settings_dialog:
		_settings_dialog = AISettingsDialog.new()
		add_child(_settings_dialog)
		_settings_dialog.settings_saved.connect(_on_settings_saved)
		_settings_dialog.setup_provider_manager(_provider_manager)
	_settings_dialog.open_with_settings(_settings)

## Apply new settings and propagate font size to all existing message widgets,
## not just future ones, so the user sees the change immediately.
func _on_settings_saved(settings: AISettings) -> void:
	_settings = settings
	if _provider_manager:
		_provider_manager.apply_settings(settings)
	_refresh_provider_ui()
	settings_saved.emit(settings)
	_apply_chrome_font_sizes()
	_update_hint_label()
	var font_size := _get_editor_font_size()
	for wrapper in _message_list.get_children():
		for child in wrapper.get_children():
			if child is MessageDisplay:
				child.update_font_size(font_size)
			elif child is ToolCallRow:
				child.update_font_size(font_size)

func _on_provider_changed(index: int) -> void:
	if _provider_manager:
		_provider_manager.set_active_provider(ProviderManager.PROVIDER_KEYS[index])
	if _settings:
		_settings.active_provider = ProviderManager.PROVIDER_KEYS[index]
		_settings.save()
	_refresh_model_dropdown()
	# Trigger health check when switching to local provider
	if _provider_manager and ProviderManager.PROVIDER_KEYS[index] == "local":
		var local := _provider_manager.get_provider("local")
		if local and local.is_configured() and not local.has_cached_models():
			local.fetch_models()

func _on_models_fetch_failed(provider_key: String, error: String) -> void:
	if provider_key != _provider_manager.get_active_provider_name():
		return
	if provider_key == "local":
		_set_status("Local server unreachable")
		# Never dump a models-probe failure into the chat during/after an aborted send —
		# Cancel-while-connecting previously left a fake "Ollama unreachable" assistant bubble.
		if _is_waiting or _suppress_transport_errors:
			return
		var error_display := MessageDisplay.create_error_message(
			"Local server unreachable: %s\n\nMake sure Ollama is running (ollama serve) and the endpoint URL is correct in Settings." % error,
			_get_editor_font_size())
		_add_message_to_list(error_display, MessageDisplay.Role.ASSISTANT)
		_scroll_to_bottom()

## Rebuild the picker popup each time it opens: a Provider section, then the
## active provider's models. Radio checks mark the current choices.
func _rebuild_model_menu() -> void:
	var popup := _model_menu.get_popup()
	popup.clear()
	if not _provider_manager:
		return
	var active := _provider_manager.get_active_provider_name()
	popup.add_separator("Provider")
	for i in ProviderManager.PROVIDER_KEYS.size():
		popup.add_radio_check_item(PROVIDER_LABELS[i], _MENU_PROVIDER_BASE + i)
		popup.set_item_checked(popup.get_item_index(_MENU_PROVIDER_BASE + i), ProviderManager.PROVIDER_KEYS[i] == active)
	popup.add_separator("Model")
	var provider := _provider_manager.get_active_provider()
	_menu_models = _models_for(provider)
	for i in _menu_models.size():
		popup.add_radio_check_item(_menu_models[i], i)
		popup.set_item_checked(popup.get_item_index(i), provider != null and _menu_models[i] == provider.model)

func _on_model_menu_id_pressed(id: int) -> void:
	if id >= _MENU_PROVIDER_BASE:
		_on_provider_changed(id - _MENU_PROVIDER_BASE)
		return
	if not _provider_manager or id < 0 or id >= _menu_models.size():
		return
	var provider := _provider_manager.get_active_provider()
	if provider is ClaudeCodeProvider:
		(provider as ClaudeCodeProvider).apply_model(_menu_models[id])
		if _settings:
			_settings.claude_code_model = _menu_models[id]
			_settings.save()
	elif provider:
		provider.model = _menu_models[id]
	_refresh_model_dropdown()

## The provider's known models, plus its current model if that is a custom one.
func _models_for(provider) -> PackedStringArray:
	var out := PackedStringArray()
	if provider == null:
		return out
	for m in provider.get_all_models():
		out.append(m)
	if not provider.model.is_empty() and not out.has(provider.model):
		out.append(provider.model)
	return out

func _on_insert_code(code: String) -> void:
	if not ContextBuilder.insert_at_cursor(code):
		_set_status("No script editor open — code copied to clipboard")
		DisplayServer.clipboard_set(code)

func _refresh_provider_ui() -> void:
	_refresh_model_dropdown()

## Update the picker chip's label to the active model (or provider if no model).
func _refresh_model_dropdown() -> void:
	if not _provider_manager or not _model_menu:
		return
	var active := _provider_manager.get_active_provider_name()
	var idx := ProviderManager.PROVIDER_KEYS.find(active)
	var provider_label: String = PROVIDER_LABELS[max(0, idx)]
	var provider := _provider_manager.get_active_provider()
	var model: String = provider.model if provider else ""
	var shown_model := model
	if active == "claude_code":
		shown_model = "Claude" if model == "default" or model.is_empty() else "Claude " + model.capitalize()
	_model_menu.text = shown_model if not shown_model.is_empty() else provider_label
	_model_menu.tooltip_text = "%s · %s" % [provider_label, model if not model.is_empty() else "no model"]
	_refresh_mode_menu()
	_layout_ctrl_row.call_deferred()

func _on_provider_models_updated(provider_key: String) -> void:
	if provider_key == _provider_manager.get_active_provider_name():
		_refresh_model_dropdown()

func _set_waiting(waiting: bool) -> void:
	_is_waiting = waiting
	_input_field.editable = not waiting
	_update_send_button()
	if not waiting:
		_set_status("")

func _set_status(text: String) -> void:
	if _status_label:
		_status_label.text = text
		_status_label.visible = not text.is_empty()

# --- Chat history persistence ---

## Build a filesystem-safe path for this project's chat history.
## Sanitizes the project name because it may contain characters invalid in filenames.
func _get_history_path() -> String:
	var project_name: String = ProjectSettings.get_setting("application/config/name", "unnamed")
	# Sanitize: keep only alphanumeric, hyphens, and underscores
	var safe_name := ""
	for ch in project_name:
		if ch.is_valid_identifier() or ch == "-":
			safe_name += ch
		else:
			safe_name += "_"
	if safe_name.is_empty():
		safe_name = "unnamed"
	return HISTORY_DIR + "/" + safe_name + ".json"

## Persist conversation to disk. Called after each completed response and
## on _exit_tree() so history survives editor restarts.
func _save_history() -> void:
	if _messages.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(HISTORY_DIR)
	var file := FileAccess.open(_get_history_path(), FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(_messages, "\t"))

## Restore conversation from disk on startup. Called from _ready() (not setup())
## so _message_list already exists from _build_ui().
func _load_history() -> void:
	var path := _get_history_path()
	if not FileAccess.file_exists(path):
		return
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		return
	var parsed := JSON.parse_string(file.get_as_text())
	if not parsed is Array:
		return
	_messages = parsed
	_restore_messages_ui()
	_restore_claude_session()
	_update_title()
	_scroll_to_bottom()

## Rebuild the UI from saved history. Unlike the live streaming path, this
## renders complete messages directly through MarkdownParser (no token-by-token).
func _restore_messages_ui() -> void:
	if _messages.is_empty():
		return
	# Remove welcome label
	if _welcome_label:
		_welcome_label.queue_free()
		_welcome_label = null
	var font_size := _get_editor_font_size()
	for entry in _messages:
		var role: String = entry.get("role", "")
		var content: String = str(entry.get("content", ""))
		if role == "user":
			var display := MessageDisplay.create_user_message(content, font_size)
			_add_message_to_list(display, MessageDisplay.Role.USER)
		elif role == "assistant":
			var display := MessageDisplay.create_assistant_message(content, font_size)
			display.insert_code_requested.connect(_on_insert_code)
			_add_message_to_list(display, MessageDisplay.Role.ASSISTANT)
		elif role == "tool":
			_add_agent_widget(ToolCallRow.from_record(entry, font_size))
		elif role == "todos":
			_add_agent_widget(TodoCard.create(entry.get("todos", []), font_size))
	_hints_sent = true

func _delete_history() -> void:
	var path := _get_history_path()
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)

# --- Send selected code ---

## Paste editor selection into the input field wrapped in a GDScript code fence.
## The user can then add their question before sending.
func send_selected_code(code: String) -> void:
	if _is_waiting or code.is_empty():
		return
	_input_field.text = "Selected code:\n```gdscript\n%s\n```\n\n" % code
	_on_input_text_changed()
	_input_field.set_caret_line(_input_field.get_line_count() - 1)
	_input_field.set_caret_column(0)
	_input_field.grab_focus()

## Scroll to the bottom after two frames — layout hasn't been computed yet
## at call time, so we wait for the engine to resolve sizes.
func _scroll_to_bottom() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	if _scroll_container:
		_scroll_container.scroll_vertical = _scroll_container.get_v_scroll_bar().max_value

# --- Agent transcript (Claude Code) ---

## Close the streaming text bubble so a tool row can follow it; store its
## text as its own assistant entry in history.
func _finish_assistant_segment() -> void:
	if _current_assistant_display == null:
		return
	_current_assistant_display.finish_streaming()
	var text := _current_assistant_display.get_text()
	if not text.strip_edges().is_empty():
		_messages.append({"role": "assistant", "content": text})
	_current_assistant_display = null

func _accepting_agent_events() -> bool:
	return _is_waiting and _accept_gen == _stream_gen

func _on_tool_started(tool_id: String, tool_name: String, input: Dictionary) -> void:
	if not _accepting_agent_events():
		return
	_stop_thinking_indicator()
	_finish_assistant_segment()
	_turn_had_output = true
	if tool_name == "TodoWrite":
		_update_todos(input.get("todos", []))
		_start_thinking_indicator()
		return
	var row := ToolCallRow.start(tool_id, tool_name, input, _get_editor_font_size())
	_add_agent_widget(row)
	_tool_rows[tool_id] = row
	var rec := row.to_record()
	_tool_records[tool_id] = rec
	_messages.append(rec)
	_start_thinking_indicator()

func _on_tool_finished(tool_id: String, result: Dictionary) -> void:
	if not _tool_rows.has(tool_id):
		return
	var row: ToolCallRow = _tool_rows[tool_id]
	if is_instance_valid(row):
		row.finish(result)
		_sync_tool_record(tool_id, row)
	_scroll_to_bottom()

func _sync_tool_record(tool_id: String, row: ToolCallRow) -> void:
	if not _tool_records.has(tool_id):
		return
	var rec: Dictionary = _tool_records[tool_id]
	var fresh := row.to_record()
	rec.clear()
	rec.merge(fresh)

func _update_todos(todos) -> void:
	if not todos is Array:
		return
	if _todo_card and is_instance_valid(_todo_card):
		_todo_card.set_todos(todos)
		_todo_record["todos"] = (todos as Array).duplicate(true)
		return
	_todo_card = TodoCard.create(todos, _get_editor_font_size())
	_add_agent_widget(_todo_card)
	_todo_record = {"role": "todos", "todos": (todos as Array).duplicate(true)}
	_messages.append(_todo_record)

func _on_permission_requested(request: Dictionary) -> void:
	if not _accepting_agent_events():
		return
	_stop_thinking_indicator()
	_finish_assistant_segment()
	_turn_had_output = true
	var card := PermissionCard.create(request, _get_editor_font_size())
	card.decided.connect(_on_permission_decided)
	_permission_cards[card.request_id] = card
	var row: ToolCallRow = _tool_rows.get(str(request.get("tool_use_id", "")))
	if row and is_instance_valid(row):
		row.prompt_slot().add_child(card)
	else:
		_add_agent_widget(card)
	_set_status("Claude is waiting for your answer")
	_scroll_to_bottom()

func _on_permission_decided(request_id: String, decision: String) -> void:
	_remove_permission_card(request_id)
	if _provider_manager:
		var p := _provider_manager.get_active_provider()
		if p:
			p.respond_permission(request_id, decision)
	if _permission_cards.is_empty():
		_set_status("")
		if _is_waiting:
			_start_thinking_indicator()

func _on_permission_cancelled(request_id: String) -> void:
	_remove_permission_card(request_id)
	if _permission_cards.is_empty():
		_set_status("")

func _remove_permission_card(request_id: String) -> void:
	var card: PermissionCard = _permission_cards.get(request_id)
	_permission_cards.erase(request_id)
	if card == null or not is_instance_valid(card):
		return
	var parent := card.get_parent()
	if parent == null:
		return
	# A card added straight to the list sits in its own wrapper.
	if parent.get_parent() == _message_list:
		_message_list.remove_child(parent)
		parent.queue_free()
	else:
		parent.remove_child(card)
		card.queue_free()

func _close_permission_cards() -> void:
	for rid in _permission_cards.keys():
		_remove_permission_card(rid)
	_permission_cards.clear()

func _mark_running_rows_stopped() -> void:
	for tool_id in _tool_rows:
		var row: ToolCallRow = _tool_rows[tool_id]
		if is_instance_valid(row) and row.is_running():
			row.finish({"is_error": true, "text": "Stopped"})
			_sync_tool_record(tool_id, row)
	_tool_rows.clear()
	_tool_records.clear()

func _reset_agent_state() -> void:
	_tool_rows.clear()
	_tool_records.clear()
	_permission_cards.clear()
	_todo_card = null
	_todo_record = {}

func _add_agent_widget(widget: Control) -> void:
	if _welcome_label:
		_welcome_label.queue_free()
		_welcome_label = null
	var wrapper := HBoxContainer.new()
	wrapper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_message_list.add_child(wrapper)
	widget.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	wrapper.add_child(widget)
	_scroll_to_bottom()

# --- Permission mode chip ---

func _refresh_mode_menu() -> void:
	if not _mode_menu:
		return
	var agent := _is_agent_provider()
	_mode_menu.visible = agent
	if not agent:
		return
	var mode := "default"
	var p := _provider_manager.get_active_provider()
	if p is ClaudeCodeProvider:
		mode = (p as ClaudeCodeProvider).permission_mode
	var idx := maxi(0, MODE_KEYS.find(mode))
	_mode_idx = idx
	_mode_menu.text = MODE_LABELS[idx]
	var icon := AIStyle.icon(MODE_ICONS[idx])
	_mode_menu.icon = icon
	var popup := _mode_menu.get_popup()
	for i in MODE_KEYS.size():
		popup.set_item_checked(popup.get_item_index(i), i == idx)

func _on_mode_menu_id_pressed(id: int) -> void:
	if id < 0 or id >= MODE_KEYS.size() or not _provider_manager:
		return
	var p := _provider_manager.get_active_provider()
	if p:
		p.set_permission_mode(MODE_KEYS[id])
	if _settings:
		_settings.claude_code_permission_mode = MODE_KEYS[id]
		_settings.save()
	_refresh_mode_menu()
	_layout_ctrl_row.call_deferred()

func _on_permission_mode_changed(mode: String) -> void:
	if _settings and mode in MODE_KEYS:
		_settings.claude_code_permission_mode = mode
		_settings.save()
	_refresh_mode_menu()
	_layout_ctrl_row.call_deferred()

# --- Claude Code session (resumed across editor restarts) ---

func _get_session_path() -> String:
	return _get_history_path().get_basename() + ".claude_session"

func _on_claude_session_changed(session_id: String) -> void:
	var path := _get_session_path()
	if session_id.is_empty():
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
		return
	DirAccess.make_dir_recursive_absolute(HISTORY_DIR)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f:
		f.store_string(session_id)

func _restore_claude_session() -> void:
	if not _provider_manager or _messages.is_empty():
		return
	var path := _get_session_path()
	if not FileAccess.file_exists(path):
		return
	var cc := _provider_manager.get_provider("claude_code")
	if cc is ClaudeCodeProvider:
		(cc as ClaudeCodeProvider).restore_session(FileAccess.get_file_as_string(path).strip_edges())
