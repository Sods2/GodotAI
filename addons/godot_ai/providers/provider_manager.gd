@tool
class_name ProviderManager
extends Node

## Routes AI requests to the active provider.
## Holds references to all providers and manages their lifecycle.
## Must be added to the scene tree so HTTPStream nodes can run _process().

signal response_token(text: String)
signal response_completed(full_text: String)
signal response_error(error: String)
signal models_updated(provider_key: String)
signal models_fetch_failed(provider_key: String, error: String)
# Agent events from the active provider (see ProviderBase).
signal tool_started(tool_id: String, tool_name: String, input: Dictionary)
signal tool_finished(tool_id: String, result: Dictionary)
signal permission_requested(request: Dictionary)
signal permission_cancelled(request_id: String)
signal permission_mode_changed(mode: String)

const PROVIDER_KEYS: Array[String] = ["claude_code", "anthropic", "openai", "openrouter", "local"]
const _FORWARDED_SIGNALS: Array[String] = [
	"response_token", "response_completed", "response_error",
	"tool_started", "tool_finished", "permission_requested",
	"permission_cancelled", "permission_mode_changed",
]

var _providers: Dictionary = {}   # String -> ProviderBase
var _active_provider_name := "claude_code"
var _active_provider: ProviderBase = null
var _settings: AISettings = null

func _init() -> void:
	_providers["claude_code"] = ClaudeCodeProvider.new()
	_providers["anthropic"] = AnthropicProvider.new()
	_providers["openai"] = OpenAIProvider.new()
	_providers["openrouter"] = OpenRouterProvider.new()
	_providers["local"] = OpenAICompatibleProvider.new()
	for key in _providers:
		_providers[key].models_fetched.connect(_on_provider_models_fetched.bind(key))
		_providers[key].models_fetch_failed.connect(_on_provider_models_fetch_failed.bind(key))

func _on_provider_models_fetched(_models: Array[String], provider_key: String) -> void:
	models_updated.emit(provider_key)

func _on_provider_models_fetch_failed(error: String, provider_key: String) -> void:
	models_fetch_failed.emit(provider_key, error)

## Registers all providers as children so their HTTPStream nodes can use the
## scene tree, then restores settings if the plugin reloads mid-session.
func _enter_tree() -> void:
	for key in _providers:
		_providers[key].set_parent_node(self)

	_active_provider = _providers[_active_provider_name]
	_connect_active_provider()

	# Re-apply settings if available (handles editor dock rebuild / script reload)
	if _settings:
		apply_settings(_settings)

## Switch the active provider. Cancels any in-flight request on the old provider
## and rewires signal connections so callers always hear from the current one.
func set_active_provider(name: String) -> void:
	if not _providers.has(name):
		push_warning("ProviderManager: unknown provider '%s'" % name)
		return
	if name == _active_provider_name and _active_provider:
		return
	if _active_provider and _active_provider.is_busy():
		_active_provider.cancel()
	_disconnect_active_provider()
	_active_provider_name = name
	_active_provider = _providers[name]
	_connect_active_provider()

func get_active_provider() -> ProviderBase:
	return _active_provider

func get_active_provider_name() -> String:
	return _active_provider_name

func get_provider(name: String) -> ProviderBase:
	return _providers.get(name, null)

func get_all_provider_names() -> Array[String]:
	var names: Array[String] = []
	for key in _providers:
		names.append(key)
	return names

## Push API keys, model, temperature, and max_tokens to each provider.
## Clears a provider's model cache when its API key changes so stale lists
## from a previous key aren't shown in the dropdown.
func apply_settings(settings: AISettings) -> void:
	_settings = settings
	set_active_provider(settings.active_provider)

	var claude_code: ClaudeCodeProvider = _providers["claude_code"]
	claude_code.claude_path_override = settings.claude_code_path
	claude_code.apply_model(settings.claude_code_model)
	claude_code.set_permission_mode(settings.claude_code_permission_mode)

	var anthropic: AnthropicProvider = _providers["anthropic"]
	if settings.anthropic_api_key != anthropic.api_key:
		anthropic.clear_model_cache()
	anthropic.api_key = settings.anthropic_api_key
	anthropic.model = settings.anthropic_model
	anthropic.temperature = settings.anthropic_temperature
	anthropic.max_tokens = settings.anthropic_max_tokens
	anthropic.set_custom_models(settings.custom_models.get("anthropic", []))

	var openai: OpenAIProvider = _providers["openai"]
	if settings.openai_api_key != openai.api_key:
		openai.clear_model_cache()
	openai.api_key = settings.openai_api_key
	openai.model = settings.openai_model
	openai.temperature = settings.openai_temperature
	openai.max_tokens = settings.openai_max_tokens
	openai.set_custom_models(settings.custom_models.get("openai", []))

	var openrouter: OpenRouterProvider = _providers["openrouter"]
	openrouter.api_key = settings.openrouter_api_key
	openrouter.model = settings.openrouter_model
	openrouter.temperature = settings.openrouter_temperature
	openrouter.max_tokens = settings.openrouter_max_tokens
	openrouter.set_custom_models(settings.custom_models.get("openrouter", []))

	var local: OpenAICompatibleProvider = _providers["local"]
	local.set_endpoint_url(settings.local_endpoint_url)
	local.api_key = settings.local_api_key
	local.model = settings.local_model
	local.temperature = settings.local_temperature
	local.max_tokens = settings.local_max_tokens
	local.set_custom_models(settings.custom_models.get("local", []))

## Forward a chat request to the active provider after a basic guard check.
func send_message(messages: Array, system_prompt: String = "") -> void:
	if not _active_provider:
		response_error.emit("No provider selected.")
		return
	_active_provider.send_message(messages, system_prompt)

func cancel() -> void:
	if _active_provider:
		_active_provider.cancel()

func is_active_provider_configured() -> bool:
	if not _active_provider:
		return false
	return _active_provider.is_configured()

# ── Signal routing ───────────────────────────────────────────────────────────

## Wire the active provider's signals to ProviderManager's own signals so
## callers (e.g. ChatPanel) don't need a direct reference to the provider.
func _connect_active_provider() -> void:
	if not _active_provider:
		return
	for sig in _FORWARDED_SIGNALS:
		var target := Signal(self, sig)
		_active_provider.connect(sig, target.emit)

## Remove signal connections from the outgoing provider before switching,
## preventing stale forwarding from a provider that is no longer active.
func _disconnect_active_provider() -> void:
	if not _active_provider:
		return
	for sig in _FORWARDED_SIGNALS:
		var target := Signal(self, sig)
		if _active_provider.is_connected(sig, target.emit):
			_active_provider.disconnect(sig, target.emit)
