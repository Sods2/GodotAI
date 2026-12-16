@tool
class_name AISettingsDialog
extends AcceptDialog

## Settings UI for GodotAI plugin.
## Provider tabs: Claude Code, Anthropic, OpenAI, OpenRouter, Local.
## Shows API key fields, model dropdowns, temperature sliders.

signal settings_saved(settings: AISettings)

var _settings: AISettings = null
var _provider_manager: ProviderManager = null

# Sync guard: OptionButton and TabContainer mirror each other's selection.
# Without this flag, changing one triggers the other's callback, which triggers
# the first again, creating an infinite recursion loop.
var _syncing: bool = false

# General tab
var _font_size_spin: SpinBox
var _focus_chat_shortcut_btn: Button
var _send_code_shortcut_btn: Button
var _send_msg_shortcut_btn: Button
var _shortcut_capture_target: Button = null
var _shortcut_capture_original: String = ""

# Provider selector
var _provider_option: OptionButton

# Tab container (kept for 2-way sync with _provider_option)
var _tabs: TabContainer

# Anthropic tab
var _anthropic_key_field: LineEdit
var _anthropic_model_option: OptionButton
var _anthropic_refresh_btn: Button
var _anthropic_temp_slider: HSlider
var _anthropic_temp_label: Label
var _anthropic_tokens_spin: SpinBox

# OpenAI tab
var _openai_key_field: LineEdit
var _openai_model_option: OptionButton
var _openai_refresh_btn: Button
var _openai_temp_slider: HSlider
var _openai_temp_label: Label
var _openai_tokens_spin: SpinBox

# OpenRouter tab
var _openrouter_key_field: LineEdit
var _openrouter_model_field: LineEdit
var _openrouter_temp_slider: HSlider
var _openrouter_temp_label: Label
var _openrouter_tokens_spin: SpinBox

# Local tab
var _local_endpoint_field: LineEdit
var _local_key_field: LineEdit
var _local_model_option: OptionButton
var _local_refresh_btn: Button
var _local_temp_slider: HSlider
var _local_temp_label: Label
var _local_tokens_spin: SpinBox
var _local_status_label: Label
var _local_preset_option: OptionButton

# Claude Code tab
var _claude_path_field: LineEdit
var _claude_found_label: Label
var _claude_model_option: OptionButton
var _claude_mode_option: OptionButton
var _claude_status_label: Label
const CLAUDE_MODES: Array[String] = ["default", "acceptEdits", "plan"]
const CLAUDE_MODE_LABELS: Array[String] = ["Ask before edits", "Edit automatically", "Plan mode (read-only)"]

# Use 127.0.0.1 (not "localhost"): on Windows "localhost" often resolves to IPv6
# ::1, but these servers bind IPv4 127.0.0.1, so Godot's HTTPClient hangs on connect.
const LOCAL_PRESETS := {
	"ollama": "http://127.0.0.1:11434/v1",
	"lm_studio": "http://127.0.0.1:1234/v1",
	"llamacpp": "http://127.0.0.1:8080/v1",
	"custom": "",
}
const LOCAL_PRESET_LABELS: Array[String] = ["Ollama", "LM Studio", "llama.cpp", "Custom"]
const LOCAL_PRESET_KEYS: Array[String] = ["ollama", "lm_studio", "llamacpp", "custom"]

func _ready() -> void:
	title = "GodotAI Settings"
	min_size = Vector2i(920, 720)
	get_ok_button().text = "Save"
	add_cancel_button("Cancel")
	confirmed.connect(_on_save)
	canceled.connect(_populate_fields)
	_build_ui()

## Call once after creating the dialog to give it access to provider model lists.
func setup_provider_manager(pm: ProviderManager) -> void:
	_provider_manager = pm
	_provider_manager.models_fetch_failed.connect(_on_models_fetch_failed)

## Populate the dialog from the given settings and show it.
## Also triggers model re-fetch if a provider has an API key but no cached models.
func open_with_settings(settings: AISettings) -> void:
	_settings = settings
	_populate_fields()
	_auto_fetch_models()
	popup_centered()

## Build the full settings UI programmatically.
## Tab 0 = General (shortcuts + font), tabs 1-3 = provider-specific settings.
func _build_ui() -> void:
	var vbox := VBoxContainer.new()
	vbox.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(vbox)

	# Active provider row
	var provider_row := HBoxContainer.new()
	vbox.add_child(provider_row)
	var provider_lbl := Label.new()
	provider_lbl.text = "Active Provider:"
	provider_lbl.custom_minimum_size.x = 140
	provider_row.add_child(provider_lbl)
	_provider_option = OptionButton.new()
	_provider_option.add_item("Claude Code (Claude subscription)", 0)
	_provider_option.add_item("Anthropic API (API key)", 1)
	_provider_option.add_item("OpenAI (ChatGPT)", 2)
	_provider_option.add_item("OpenRouter", 3)
	_provider_option.add_item("Local (Ollama / LM Studio)", 4)
	_provider_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_provider_option.item_selected.connect(_on_provider_option_selected)
	provider_row.add_child(_provider_option)

	vbox.add_child(HSeparator.new())

	# Tab container for provider-specific settings
	_tabs = TabContainer.new()
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tabs.tab_changed.connect(_on_tab_changed)
	vbox.add_child(_tabs)

	_tabs.add_child(_build_general_tab())
	_tabs.add_child(_build_claude_code_tab())
	_tabs.add_child(_build_anthropic_tab())
	_tabs.add_child(_build_openai_tab())
	_tabs.add_child(_build_openrouter_tab())
	_tabs.add_child(_build_local_tab())

func _build_general_tab() -> Control:
	var container := VBoxContainer.new()
	container.name = "General"
	container.add_theme_constant_override("separation", 8)
	_font_size_spin = _add_spinbox_row(container, "Font Size:", 10, 48, 18)

	container.add_child(HSeparator.new())

	var sc_header := Label.new()
	sc_header.text = "Keyboard Shortcuts"
	sc_header.add_theme_font_size_override("font_size", 20)
	container.add_child(sc_header)

	_focus_chat_shortcut_btn = _add_shortcut_row(container, "Focus Chat:", "Ctrl+/")
	_send_code_shortcut_btn = _add_shortcut_row(container, "Send Selected Code:", "Ctrl+Shift+/")
	_send_msg_shortcut_btn = _add_shortcut_row(container, "Send Message:", "Ctrl+Enter")

	return container

## Build a shortcut capture row: label + button showing the current shortcut +
## Reset button. Pressing the shortcut button enters capture mode via
## _on_shortcut_button_pressed(), which makes _input() intercept the next keypress.
func _add_shortcut_row(parent: VBoxContainer, label_text: String, default_shortcut: String) -> Button:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.custom_minimum_size.x = 180
	row.add_child(lbl)
	var shortcut_btn := Button.new()
	shortcut_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shortcut_btn.pressed.connect(_on_shortcut_button_pressed.bind(shortcut_btn))
	row.add_child(shortcut_btn)
	var reset_btn := Button.new()
	reset_btn.text = "Reset"
	reset_btn.pressed.connect(func(): shortcut_btn.text = default_shortcut)
	row.add_child(reset_btn)
	return shortcut_btn

func _build_claude_code_tab() -> Control:
	var container := VBoxContainer.new()
	container.name = "Claude Code"
	container.add_theme_constant_override("separation", 8)

	var intro := Label.new()
	intro.text = "Uses your Claude subscription through the official Claude Code CLI. Claude can read and edit project files and asks before it changes anything (unless you switch to Edit automatically)."
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD
	intro.add_theme_color_override("font_color", Color(0.7, 0.7, 0.7))
	container.add_child(intro)

	# CLI path (optional override) + where it was found
	var path_row := HBoxContainer.new()
	container.add_child(path_row)
	var path_lbl := Label.new()
	path_lbl.text = "CLI path:"
	path_lbl.custom_minimum_size.x = 140
	path_row.add_child(path_lbl)
	_claude_path_field = LineEdit.new()
	_claude_path_field.placeholder_text = "Leave empty to find claude automatically"
	_claude_path_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_claude_path_field.text_changed.connect(func(_t): _refresh_claude_found())
	path_row.add_child(_claude_path_field)

	_claude_found_label = Label.new()
	_claude_found_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_claude_found_label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	container.add_child(_claude_found_label)

	_claude_model_option = _add_model_dropdown(container, "Model:", [])
	_claude_model_option.tooltip_text = "default uses the model your Claude plan picks"

	var mode_row := HBoxContainer.new()
	container.add_child(mode_row)
	var mode_lbl := Label.new()
	mode_lbl.text = "Edits:"
	mode_lbl.custom_minimum_size.x = 140
	mode_row.add_child(mode_lbl)
	_claude_mode_option = OptionButton.new()
	for l in CLAUDE_MODE_LABELS:
		_claude_mode_option.add_item(l)
	_claude_mode_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_row.add_child(_claude_mode_option)

	container.add_child(HSeparator.new())

	var auth_row := HBoxContainer.new()
	container.add_child(auth_row)
	var auth_lbl := Label.new()
	auth_lbl.text = "Sign-in:"
	auth_lbl.custom_minimum_size.x = 140
	auth_row.add_child(auth_lbl)
	var check_btn := Button.new()
	check_btn.text = "Check"
	check_btn.pressed.connect(_on_claude_check_pressed)
	auth_row.add_child(check_btn)
	var login_btn := Button.new()
	login_btn.text = "Sign in…"
	login_btn.tooltip_text = "Opens a terminal running `claude auth login`"
	login_btn.pressed.connect(_on_claude_login_pressed)
	auth_row.add_child(login_btn)
	_claude_status_label = Label.new()
	_claude_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_claude_status_label.clip_text = true
	_claude_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	auth_row.add_child(_claude_status_label)

	var hint := Label.new()
	hint.text = "Sign in once with `claude auth login`. GodotAI only runs the CLI; it never reads your Claude credentials."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD
	hint.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	container.add_child(hint)
	return container

func _claude_exe() -> String:
	return ClaudeCli.find(_claude_path_field.text if _claude_path_field else "")

func _refresh_claude_found() -> void:
	if not _claude_found_label:
		return
	var exe := _claude_exe()
	if exe.is_empty():
		_claude_found_label.text = "Claude Code CLI not found. Install it from %s, or enter its path above." % ClaudeCli.INSTALL_URL
		_claude_found_label.add_theme_color_override("font_color", Color(0.9, 0.4, 0.35))
	else:
		_claude_found_label.text = "Using " + exe
		_claude_found_label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))

func _on_claude_check_pressed() -> void:
	var status := ClaudeCli.auth_status(_claude_exe())
	_claude_status_label.text = str(status.get("text", ""))
	_claude_status_label.tooltip_text = _claude_status_label.text
	var ok: bool = status.get("logged_in", false)
	_claude_status_label.add_theme_color_override("font_color", Color(0.4, 0.8, 0.4) if ok else Color(0.9, 0.4, 0.35))

func _on_claude_login_pressed() -> void:
	var err := ClaudeCli.open_login_terminal(_claude_exe())
	if err.is_empty():
		_claude_status_label.text = "Finish signing in in the terminal, then press Check."
		_claude_status_label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	else:
		_claude_status_label.text = err
		_claude_status_label.add_theme_color_override("font_color", Color(0.9, 0.4, 0.35))
	_claude_status_label.tooltip_text = _claude_status_label.text

func _build_anthropic_tab() -> Control:
	var container := VBoxContainer.new()
	container.name = "Anthropic"
	container.add_theme_constant_override("separation", 8)

	_anthropic_key_field = _add_key_row(container, "API Key:")
	# Model dropdown populated in _populate_fields() via ProviderManager
	_anthropic_model_option = _add_model_dropdown(container, "Model:", [])
	_anthropic_refresh_btn = Button.new()
	_anthropic_refresh_btn.text = "Refresh"
	_anthropic_refresh_btn.pressed.connect(func(): _start_model_fetch("anthropic"))
	_anthropic_model_option.get_parent().add_child(_anthropic_refresh_btn)
	var temp_r := _add_temperature_row(container, "Temperature:",
		func(v): _anthropic_temp_label.text = "%.2f" % v)
	_anthropic_temp_slider = temp_r.slider
	_anthropic_temp_label = temp_r.label
	_anthropic_tokens_spin = _add_spinbox_row(container, "Max Tokens:", 1, 8192, 4096)

	return container

func _build_openai_tab() -> Control:
	var container := VBoxContainer.new()
	container.name = "OpenAI"
	container.add_theme_constant_override("separation", 8)

	_openai_key_field = _add_key_row(container, "API Key:")
	_openai_model_option = _add_model_dropdown(container, "Model:", [])
	_openai_refresh_btn = Button.new()
	_openai_refresh_btn.text = "Refresh"
	_openai_refresh_btn.pressed.connect(func(): _start_model_fetch("openai"))
	_openai_model_option.get_parent().add_child(_openai_refresh_btn)
	var temp_r := _add_temperature_row(container, "Temperature:",
		func(v): _openai_temp_label.text = "%.2f" % v)
	_openai_temp_slider = temp_r.slider
	_openai_temp_label = temp_r.label
	_openai_tokens_spin = _add_spinbox_row(container, "Max Tokens:", 1, 16384, 4096)

	return container

func _build_openrouter_tab() -> Control:
	var container := VBoxContainer.new()
	container.name = "OpenRouter"
	container.add_theme_constant_override("separation", 8)

	_openrouter_key_field = _add_key_row(container, "API Key:")

	# OpenRouter: free-text model field (supports any model string)
	var model_row := HBoxContainer.new()
	container.add_child(model_row)
	var lbl := Label.new()
	lbl.text = "Model:"
	lbl.custom_minimum_size.x = 140
	model_row.add_child(lbl)
	_openrouter_model_field = LineEdit.new()
	_openrouter_model_field.placeholder_text = "e.g. anthropic/claude-opus-4"
	_openrouter_model_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	model_row.add_child(_openrouter_model_field)

	var temp_r := _add_temperature_row(container, "Temperature:",
		func(v): _openrouter_temp_label.text = "%.2f" % v)
	_openrouter_temp_slider = temp_r.slider
	_openrouter_temp_label = temp_r.label
	_openrouter_tokens_spin = _add_spinbox_row(container, "Max Tokens:", 1, 16384, 4096)

	var hint := Label.new()
	hint.text = "Browse models at openrouter.ai/models"
	hint.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	container.add_child(hint)

	return container

func _build_local_tab() -> Control:
	var container := VBoxContainer.new()
	container.name = "Local"
	container.add_theme_constant_override("separation", 8)

	# Server Preset
	var preset_row := HBoxContainer.new()
	container.add_child(preset_row)
	var preset_lbl := Label.new()
	preset_lbl.text = "Server Preset:"
	preset_lbl.custom_minimum_size.x = 140
	preset_row.add_child(preset_lbl)
	_local_preset_option = OptionButton.new()
	for label in LOCAL_PRESET_LABELS:
		_local_preset_option.add_item(label)
	_local_preset_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_local_preset_option.item_selected.connect(_on_local_preset_selected)
	preset_row.add_child(_local_preset_option)

	# Endpoint URL
	var url_row := HBoxContainer.new()
	container.add_child(url_row)
	var url_lbl := Label.new()
	url_lbl.text = "Endpoint URL:"
	url_lbl.custom_minimum_size.x = 140
	url_row.add_child(url_lbl)
	_local_endpoint_field = LineEdit.new()
	_local_endpoint_field.placeholder_text = "http://localhost:11434/v1"
	_local_endpoint_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	url_row.add_child(_local_endpoint_field)
	_local_status_label = Label.new()
	_local_status_label.custom_minimum_size.x = 100
	url_row.add_child(_local_status_label)

	# API key (optional)
	_local_key_field = _add_key_row(container, "API Key (optional):")
	_local_key_field.placeholder_text = "Leave empty for Ollama"

	# Model dropdown with refresh
	_local_model_option = _add_model_dropdown(container, "Model:", [])
	_local_refresh_btn = Button.new()
	_local_refresh_btn.text = "Refresh"
	_local_refresh_btn.pressed.connect(func():
		var local := _provider_manager.get_provider("local") if _provider_manager else null
		if local:
			local.clear_model_cache()
		_start_model_fetch("local")
	)
	_local_model_option.get_parent().add_child(_local_refresh_btn)

	var temp_r := _add_temperature_row(container, "Temperature:",
		func(v): _local_temp_label.text = "%.2f" % v)
	_local_temp_slider = temp_r.slider
	_local_temp_label = temp_r.label
	_local_tokens_spin = _add_spinbox_row(container, "Max Tokens:", 1, 65536, 4096)

	var hint := Label.new()
	hint.text = "Works with Ollama, LM Studio, llama.cpp, or any OpenAI-compatible server."
	hint.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	container.add_child(hint)

	return container

# --- Shortcut capture ---

## Enter capture mode: record which button triggered it and change its label
## to "Press a key..." so _input() knows to intercept the next keypress.
func _on_shortcut_button_pressed(btn: Button) -> void:
	# Cancel any previous capture first
	if _shortcut_capture_target != null:
		_shortcut_capture_target.text = _shortcut_capture_original
		_shortcut_capture_target = null
	_shortcut_capture_original = btn.text
	_shortcut_capture_target = btn
	btn.text = "Press a key..."

## Capture mode handler: ignores modifier-only presses (Ctrl alone isn't a
## valid shortcut), Escape cancels without saving, any other key commits the
## new shortcut string and exits capture mode.
func _input(event: InputEvent) -> void:
	if _shortcut_capture_target == null:
		return
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key_event := event as InputEventKey
	# Ignore bare modifier-only presses
	if key_event.keycode in [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]:
		return
	get_viewport().set_input_as_handled()
	if key_event.keycode == KEY_ESCAPE:
		_shortcut_capture_target.text = _shortcut_capture_original
	else:
		var shortcut_str := AISettings.event_to_shortcut_string(key_event)
		_shortcut_capture_target.text = shortcut_str if not shortcut_str.is_empty() else _shortcut_capture_original
	_shortcut_capture_target = null

# --- Tab / provider-option sync (3.2) ---

## Sync TabContainer to match the provider OptionButton selection.
## _syncing guard prevents infinite recursion with _on_tab_changed().
func _on_provider_option_selected(index: int) -> void:
	if _syncing:
		return
	_syncing = true
	_tabs.current_tab = index + 1  # General tab is at index 0
	_syncing = false

## Sync provider OptionButton to match the TabContainer selection.
## _syncing guard prevents infinite recursion with _on_provider_option_selected().
func _on_tab_changed(index: int) -> void:
	if _syncing:
		return
	if index < 1:
		return  # General tab — no provider to sync
	_syncing = true
	_provider_option.selected = index - 1
	_syncing = false

# --- Helpers ---

func _add_key_row(parent: VBoxContainer, label_text: String) -> LineEdit:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.custom_minimum_size.x = 140
	row.add_child(lbl)
	var field := LineEdit.new()
	field.secret = true
	field.placeholder_text = "sk-..."
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(field)
	return field

func _add_model_dropdown(parent: VBoxContainer, label_text: String, models: Array[String]) -> OptionButton:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.custom_minimum_size.x = 140
	row.add_child(lbl)
	var dropdown := OptionButton.new()
	for m in models:
		dropdown.add_item(m)
	dropdown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(dropdown)
	return dropdown

## Returns {"slider": HSlider, "label": Label} — avoids fragile child-index access.
func _add_temperature_row(parent: VBoxContainer, label_text: String, on_change: Callable) -> Dictionary:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.custom_minimum_size.x = 140
	row.add_child(lbl)
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 2.0
	slider.step = 0.01
	slider.value = 0.7
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(slider)
	var val_lbl := Label.new()
	val_lbl.text = "0.70"
	val_lbl.custom_minimum_size.x = 40
	row.add_child(val_lbl)
	slider.value_changed.connect(on_change)
	return {"slider": slider, "label": val_lbl}

func _add_spinbox_row(parent: VBoxContainer, label_text: String, min_val: int, max_val: int, default_val: int) -> SpinBox:
	var row := HBoxContainer.new()
	parent.add_child(row)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.custom_minimum_size.x = 140
	row.add_child(lbl)
	var spin := SpinBox.new()
	spin.min_value = min_val
	spin.max_value = max_val
	spin.value = default_val
	spin.step = 1
	spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spin)
	return spin

func _populate_model_dropdown(dropdown: OptionButton, models: Array[String], current: String) -> void:
	dropdown.clear()
	for m in models:
		dropdown.add_item(m)
	_set_dropdown_to(dropdown, current)

# --- Dynamic model fetching ---

## Trigger model fetches for providers that have an API key but haven't
## cached their model list yet. Called when the dialog opens so the
## models dropdown is always up-to-date.
func _auto_fetch_models() -> void:
	if not _provider_manager or not _settings:
		return
	var anthropic := _provider_manager.get_provider("anthropic")
	if anthropic and anthropic.is_configured() and not anthropic.has_cached_models():
		_start_model_fetch("anthropic")
	var openai := _provider_manager.get_provider("openai")
	if openai and openai.is_configured() and not openai.has_cached_models():
		_start_model_fetch("openai")
	var local := _provider_manager.get_provider("local")
	if local and local.is_configured() and not local.has_cached_models():
		_start_model_fetch("local")

## Start an async model fetch: delegate to the provider, connect a one-shot
## signal for the result, and show "Loading..." on the refresh button.
func _start_model_fetch(provider_key: String) -> void:
	if not _provider_manager:
		return
	var provider := _provider_manager.get_provider(provider_key)
	if not provider or provider.is_fetching_models():
		return
	var btn: Button
	match provider_key:
		"anthropic": btn = _anthropic_refresh_btn
		"openai": btn = _openai_refresh_btn
		"local": btn = _local_refresh_btn
		_: return
	if not btn:
		return
	btn.text = "Loading..."
	btn.disabled = true
	if provider_key == "local" and _local_status_label:
		_local_status_label.text = "Checking..."
		_local_status_label.add_theme_color_override("font_color", Color(0.6, 0.6, 0.6))
	provider.models_fetched.connect(
		func(models: Array[String]): _on_models_fetched(provider_key, models),
		CONNECT_ONE_SHOT
	)
	provider.fetch_models()

## Handle fetched models: repopulate the dropdown while preserving the
## user's current selection (even if it wasn't in the fetched list).
func _on_models_fetched(provider_key: String, models: Array[String]) -> void:
	var dropdown: OptionButton
	var btn: Button
	match provider_key:
		"anthropic":
			dropdown = _anthropic_model_option
			btn = _anthropic_refresh_btn
		"openai":
			dropdown = _openai_model_option
			btn = _openai_refresh_btn
		"local":
			dropdown = _local_model_option
			btn = _local_refresh_btn
		_:
			return

	# Preserve the current selection even if it isn't in the fetched list.
	var current_model := ""
	if dropdown.selected >= 0 and dropdown.item_count > 0:
		current_model = dropdown.get_item_text(dropdown.selected)

	var all_models: Array[String] = []
	for m in models:
		all_models.append(m)
	if not current_model.is_empty() and not all_models.has(current_model):
		all_models.insert(0, current_model)

	_populate_model_dropdown(dropdown, all_models, current_model)
	btn.text = "Refresh"
	btn.disabled = false
	if provider_key == "local" and _local_status_label:
		if not models.is_empty():
			_local_status_label.text = "Connected"
			_local_status_label.add_theme_color_override("font_color", Color(0.4, 0.8, 0.4))

func _on_models_fetch_failed(provider_key: String, _error: String) -> void:
	if provider_key != "local":
		return
	if _local_status_label:
		_local_status_label.text = "Unreachable"
		_local_status_label.add_theme_color_override("font_color", Color(0.9, 0.3, 0.3))
	if _local_refresh_btn:
		_local_refresh_btn.text = "Refresh"
		_local_refresh_btn.disabled = false

func _on_local_preset_selected(index: int) -> void:
	if index < 0 or index >= LOCAL_PRESET_KEYS.size():
		return
	var key := LOCAL_PRESET_KEYS[index]
	var url: String = LOCAL_PRESETS[key]
	if url.is_empty():
		return  # "Custom" — leave URL field for manual editing
	_local_endpoint_field.text = url
	var local := _provider_manager.get_provider("local") if _provider_manager else null
	if local:
		local.set_endpoint_url(url)
		local.clear_model_cache()
		_start_model_fetch("local")

# --- Populate / Save ---

## Populate all UI fields from the current AISettings. Also serves as the
## Cancel handler — restoring fields to their last-saved state.
func _populate_fields() -> void:
	if not _settings:
		return

	# Cancel any in-progress shortcut capture
	_shortcut_capture_target = null

	_font_size_spin.value = _settings.font_size
	_focus_chat_shortcut_btn.text = _settings.shortcut_focus_chat
	_send_code_shortcut_btn.text = _settings.shortcut_send_code
	_send_msg_shortcut_btn.text = _settings.shortcut_send_message

	# Active provider — sync both dropdown and tab without feedback loop
	var idx := ProviderManager.PROVIDER_KEYS.find(_settings.active_provider)
	if idx < 0:
		idx = 0
	_syncing = true
	_provider_option.selected = idx
	_tabs.current_tab = idx + 1  # General tab is at index 0
	_syncing = false

	# Populate model dropdowns using the full combined list (hardcoded + fetched + custom).
	if _provider_manager:
		var anthropic := _provider_manager.get_provider("anthropic")
		_populate_model_dropdown(_anthropic_model_option, anthropic.get_all_models(), _settings.anthropic_model)

		var openai := _provider_manager.get_provider("openai")
		_populate_model_dropdown(_openai_model_option, openai.get_all_models(), _settings.openai_model)

	# Claude Code
	_claude_path_field.text = _settings.claude_code_path
	var claude_models: Array[String] = ClaudeCodeProvider.new().get_available_models()
	if not claude_models.has(_settings.claude_code_model):
		claude_models.append(_settings.claude_code_model)
	_populate_model_dropdown(_claude_model_option, claude_models, _settings.claude_code_model)
	_claude_mode_option.selected = maxi(0, CLAUDE_MODES.find(_settings.claude_code_permission_mode))
	_refresh_claude_found()

	# Anthropic
	_anthropic_key_field.text = _settings.anthropic_api_key
	_anthropic_temp_slider.value = _settings.anthropic_temperature
	_anthropic_tokens_spin.value = _settings.anthropic_max_tokens

	# OpenAI
	_openai_key_field.text = _settings.openai_api_key
	_openai_temp_slider.value = _settings.openai_temperature
	_openai_tokens_spin.value = _settings.openai_max_tokens

	# OpenRouter
	_openrouter_key_field.text = _settings.openrouter_api_key
	_openrouter_model_field.text = _settings.openrouter_model
	_openrouter_temp_slider.value = _settings.openrouter_temperature
	_openrouter_tokens_spin.value = _settings.openrouter_max_tokens

	# Local
	if _local_endpoint_field:
		var preset_idx := LOCAL_PRESET_KEYS.find(_settings.local_server_preset)
		if preset_idx < 0:
			preset_idx = LOCAL_PRESET_KEYS.find("custom")
		_local_preset_option.selected = preset_idx
		_local_endpoint_field.text = _settings.local_endpoint_url
		_local_key_field.text = _settings.local_api_key
		_local_temp_slider.value = _settings.local_temperature
		_local_tokens_spin.value = _settings.local_max_tokens
		if _provider_manager:
			var local := _provider_manager.get_provider("local")
			_populate_model_dropdown(_local_model_option, local.get_all_models(), _settings.local_model)

func _set_dropdown_to(dropdown: OptionButton, value: String) -> void:
	for i in dropdown.item_count:
		if dropdown.get_item_text(i) == value:
			dropdown.selected = i
			return
	dropdown.selected = 0

## Harvest all UI values into AISettings, persist to disk, and emit
## settings_saved so plugin.gd can update its provider cache and shortcuts.
func _on_save() -> void:
	if not _settings:
		_settings = AISettings.new()

	_settings.active_provider = ProviderManager.PROVIDER_KEYS[_provider_option.selected]
	_settings.font_size = int(_font_size_spin.value)
	_settings.shortcut_focus_chat = _focus_chat_shortcut_btn.text
	_settings.shortcut_send_code = _send_code_shortcut_btn.text
	_settings.shortcut_send_message = _send_msg_shortcut_btn.text

	_settings.claude_code_path = _claude_path_field.text.strip_edges()
	_settings.claude_code_model = _claude_model_option.get_item_text(_claude_model_option.selected) if _claude_model_option.selected >= 0 else "default"
	_settings.claude_code_permission_mode = CLAUDE_MODES[maxi(0, _claude_mode_option.selected)]

	_settings.anthropic_api_key = _anthropic_key_field.text.strip_edges()
	_settings.anthropic_model = _anthropic_model_option.get_item_text(_anthropic_model_option.selected)
	_settings.anthropic_temperature = _anthropic_temp_slider.value
	_settings.anthropic_max_tokens = int(_anthropic_tokens_spin.value)

	_settings.openai_api_key = _openai_key_field.text.strip_edges()
	_settings.openai_model = _openai_model_option.get_item_text(_openai_model_option.selected)
	_settings.openai_temperature = _openai_temp_slider.value
	_settings.openai_max_tokens = int(_openai_tokens_spin.value)

	_settings.openrouter_api_key = _openrouter_key_field.text.strip_edges()
	_settings.openrouter_model = _openrouter_model_field.text.strip_edges()
	_settings.openrouter_temperature = _openrouter_temp_slider.value
	_settings.openrouter_max_tokens = int(_openrouter_tokens_spin.value)

	if _local_endpoint_field:
		_settings.local_endpoint_url = _local_endpoint_field.text.strip_edges()
		_settings.local_server_preset = LOCAL_PRESET_KEYS[_local_preset_option.selected] if _local_preset_option.selected >= 0 else "custom"
		_settings.local_api_key = _local_key_field.text.strip_edges()
		_settings.local_model = _local_model_option.get_item_text(_local_model_option.selected) if _local_model_option.item_count > 0 else ""
		_settings.local_temperature = _local_temp_slider.value
		_settings.local_max_tokens = int(_local_tokens_spin.value)

	# Register custom models that are not in any provider's known list.
	if _provider_manager:
		var anthropic := _provider_manager.get_provider("anthropic")
		if not _settings.anthropic_model.is_empty() and \
				not (_settings.anthropic_model in anthropic.get_available_models()):
			_settings.add_custom_model("anthropic", _settings.anthropic_model)

		var openai := _provider_manager.get_provider("openai")
		if not _settings.openai_model.is_empty() and \
				not (_settings.openai_model in openai.get_available_models()):
			_settings.add_custom_model("openai", _settings.openai_model)

		var openrouter := _provider_manager.get_provider("openrouter")
		if not _settings.openrouter_model.is_empty() and \
				not (_settings.openrouter_model in openrouter.get_available_models()):
			_settings.add_custom_model("openrouter", _settings.openrouter_model)

		var local := _provider_manager.get_provider("local")
		if not _settings.local_model.is_empty() and \
				not (_settings.local_model in local.get_available_models()):
			_settings.add_custom_model("local", _settings.local_model)

	# Save to disk immediately so settings survive an editor crash.
	_settings.save()
	settings_saved.emit(_settings)
