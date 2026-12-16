@tool
class_name AIErrorFormat
extends RefCounted

## Turns raw provider/transport errors ("Network error: HTTP 502: {json...}")
## into a short title, a readable detail line and an optional hint for the
## chat panel's error card.

const MAX_DETAIL := 400

## Returns {"title": String, "detail": String, "hint": String, "raw": String}.
static func describe(raw: String) -> Dictionary:
	var text := raw.strip_edges()
	if text.begins_with("Network error: "):
		text = text.substr("Network error: ".length())

	var code := 0
	var re := RegEx.new()
	re.compile("^HTTP (\\d{3}):\\s*([\\s\\S]*)$")
	var m := re.search(text)
	if m:
		code = int(m.get_string(1))
		text = m.get_string(2).strip_edges()

	var detail := _extract_message(text)
	if detail.is_empty():
		detail = "HTTP %d" % code if code > 0 else "Unknown error"

	var low := detail.to_lower()
	var title := "Request failed"
	var hint := ""
	if low.contains("claude code cli not found"):
		title = "Claude Code CLI not found"
	elif low.contains("auth login") or low.contains("failed to authenticate") or low.contains("sign-in expired"):
		title = "Claude sign-in expired"
		hint = "Run `claude auth login` in a terminal, then send your message again."
		if low.contains("claude auth login"):
			hint = ""  # the message already says what to do
	elif low.contains("api key not set"):
		title = "API key missing"
	elif code == 401 or code == 403 or low.contains("invalid x-api-key") or low.contains("invalid api key") or low.contains("incorrect api key"):
		title = "Authentication failed"
		hint = "Check the API key for this provider in Settings."
	elif code == 404 and (low.contains("model") or low.contains("not found")):
		title = "Model not found"
		hint = "Pick another model from the model menu, or check the model name in Settings."
	elif code == 429 or low.contains("rate limit"):
		title = "Rate limited"
		hint = "Wait a moment, then try again."
	elif code == 529 or low.contains("overloaded"):
		title = "Service overloaded"
		hint = "The provider is busy. Try again shortly."
	elif low.begins_with("failed to connect") or low.contains("connection closed") or low.contains("timed out") or low.contains("unreachable"):
		title = "Can't reach the server"
		hint = "Check your connection, or that the local server is running."
	elif code >= 500:
		title = "Server error (%d)" % code
	elif code >= 400:
		title = "Request rejected (%d)" % code

	if detail.length() > MAX_DETAIL:
		detail = detail.substr(0, MAX_DETAIL) + "…"
	return {"title": title, "detail": detail, "hint": hint, "raw": raw}

## Dig the human-readable message out of a JSON error body. Handles OpenAI
## ({"error": {"message"}}), Anthropic ({"type": "error", "error": {...}}),
## plain {"message"}/{"detail"}, and a JSON object nested as a string
## (older GodotAI builds forwarded the Claude CLI's whole result object).
static func _extract_message(text: String, depth: int = 0) -> String:
	if depth > 3:
		return text
	var t := text.strip_edges()
	if not (t.begins_with("{") or t.begins_with("[")):
		return t
	var parsed = JSON.parse_string(t)
	if parsed == null:
		return t
	if parsed is Array:
		if parsed.is_empty():
			return t
		parsed = parsed[0]
	if not parsed is Dictionary:
		return t
	var candidate := ""
	var err = parsed.get("error")
	if err is Dictionary:
		candidate = str(err.get("message", ""))
	elif err is String:
		candidate = err
	if candidate.is_empty():
		for key in ["result", "message", "detail"]:
			if parsed.get(key) is String and not str(parsed.get(key)).is_empty():
				candidate = parsed.get(key)
				break
	if candidate.is_empty():
		return t
	return _extract_message(candidate, depth + 1)
