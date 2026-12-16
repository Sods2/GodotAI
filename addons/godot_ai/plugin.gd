@tool
extends EditorPlugin

## GodotAI - AI coding assistant for Godot.
## Main EditorPlugin entry point.
## Registers the chat panel, wires providers, loads settings.

const PANEL_NAME := "AI Chat"
# 280 / 1280 from dock-width preference shots on a 1280×800 editor (~22%).
const DOCK_WIDTH_RATIO := 280.0 / 1280.0
const DOCK_WIDTH_FLOOR_PX := 200

var _chat_panel: ChatPanel
var _provider_manager: ProviderManager
var _settings: AISettings
var _parsed_focus_chat: Dictionary = {}
var _parsed_send_code: Dictionary = {}

## Initialize the plugin: create ProviderManager (must be in tree for HTTP),
## create ChatPanel with injected dependencies, connect settings_saved to
## keep shortcut cache in sync, and register the dock panel.
func _enter_tree() -> void:
	_settings = AISettings.new()
	_settings.load()

	_provider_manager = ProviderManager.new()
	add_child(_provider_manager)
	_provider_manager.apply_settings(_settings)

	_chat_panel = ChatPanel.new()
	_chat_panel.setup(_provider_manager, _settings)
	_chat_panel.settings_saved.connect(_on_chat_settings_saved)

	_chat_panel.name = PANEL_NAME
	add_control_to_dock(DOCK_SLOT_RIGHT_UL, _chat_panel)
	# Preferred width ≈ 22% of editor (280px on a 1280-wide window from Purple's pick).
	call_deferred("_apply_preferred_dock_width")

	_cache_shortcuts()

## Teardown: save settings to disk (batched here instead of per-change),
## remove the dock panel, and free all nodes to avoid leaks.
func _exit_tree() -> void:
	if _chat_panel:
		remove_control_from_docks(_chat_panel)
		_chat_panel.queue_free()
		_chat_panel = null

	if _provider_manager:
		_provider_manager.queue_free()
		_provider_manager = null

	if _settings:
		_settings.save()
		_settings = null

## Size the AI Chat dock as a fraction of the editor width so it scales across
## resolutions. Tries the enclosing left/right SplitContainer first; falls back
## to a minimum-size hint on the panel. Runs once on enable (does not fight
## later manual drags on every resize).
func _apply_preferred_dock_width(attempt: int = 0) -> void:
	if _chat_panel == null or not is_instance_valid(_chat_panel):
		return
	var base := EditorInterface.get_base_control()
	var editor_w := base.size.x if base else 0.0
	if editor_w <= 1.0:
		editor_w = _chat_panel.get_viewport().get_visible_rect().size.x
	if editor_w <= 1.0:
		if attempt < 5:
			call_deferred("_apply_preferred_dock_width", attempt + 1)
		return
	var target := maxi(DOCK_WIDTH_FLOOR_PX, int(round(editor_w * DOCK_WIDTH_RATIO)))
	if _try_set_split_dock_width(_chat_panel, target):
		return
	if attempt < 5:
		# Split sizes often settle a frame or two after add_control_to_dock.
		call_deferred("_apply_preferred_dock_width", attempt + 1)
		return
	_chat_panel.custom_minimum_size.x = float(target)

func _try_set_split_dock_width(control: Control, target_px: int) -> bool:
	var node: Node = control.get_parent()
	while node:
		if node is SplitContainer:
			var split := node as SplitContainer
			# Left/right split only (vertical == false in Godot 4).
			if split.is_vertical():
				node = node.get_parent()
				continue
			var total := split.size.x
			if total <= 1.0:
				node = node.get_parent()
				continue
			# Right-side dock: keep `target_px` on the trailing side of the split.
			var child_count := split.get_child_count()
			var dock_is_trailing := false
			var walk: Node = control
			while walk and walk != split:
				if walk.get_parent() == split:
					dock_is_trailing = walk.get_index() == child_count - 1
					break
				walk = walk.get_parent()
			if dock_is_trailing:
				split.split_offset = int(total - target_px)
			else:
				split.split_offset = target_px
			return true
		node = node.get_parent()
	return false

func _cache_shortcuts() -> void:
	_parsed_focus_chat = AISettings.parse_shortcut(_settings.shortcut_focus_chat)
	_parsed_send_code = AISettings.parse_shortcut(_settings.shortcut_send_code)

func _on_chat_settings_saved(_s: AISettings) -> void:
	_cache_shortcuts()

## Global shortcut handler. Uses _shortcut_input() instead of _input() because
## it fires before UI controls consume the event, so shortcuts work even when
## a TextEdit or other input node has focus.
func _shortcut_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	var key_event := event as InputEventKey
	if AISettings.matches_event(key_event, _parsed_focus_chat):
		if _chat_panel and _chat_panel._input_field:
			_chat_panel._input_field.grab_focus()
			get_viewport().set_input_as_handled()
	elif AISettings.matches_event(key_event, _parsed_send_code):
		_send_selected_code_to_chat()
		get_viewport().set_input_as_handled()

func _send_selected_code_to_chat() -> void:
	if not _chat_panel:
		return
	var selected := ContextBuilder.get_selected_code()
	if selected.is_empty():
		return
	_chat_panel.send_selected_code(selected)
