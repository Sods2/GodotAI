@tool
class_name AIStyle
extends RefCounted

## Shared look for the chat panel. Colors come from the editor theme where
## possible so the panel follows light/dark/custom themes; the fallbacks match
## Godot's default dark theme.

const ACCENT := Color(0.851, 0.467, 0.341)  # Claude clay, #D97757
const ACCENT_TEXT := Color(0.102, 0.114, 0.133)  # dark text on ACCENT

static func _theme() -> Theme:
	if Engine.is_editor_hint():
		return EditorInterface.get_editor_theme()
	return null

static func _editor_color(name: String, fallback: Color) -> Color:
	var t := _theme()
	if t and t.has_color(name, "Editor"):
		return t.get_color(name, "Editor")
	return fallback

static func is_dark() -> bool:
	return base().get_luminance() < 0.5

## Dock background.
static func base() -> Color:
	return _editor_color("base_color", Color(0.129, 0.145, 0.169))

## Slightly raised surface: user cards, input box, inline chips.
static func surface() -> Color:
	var b := base()
	return b.lightened(0.06) if is_dark() else b.darkened(0.04)

## Recessed surface: code block body.
static func sunken() -> Color:
	var b := base()
	return b.darkened(0.22) if is_dark() else b.lightened(0.5)

## Code block header strip.
static func code_header() -> Color:
	var b := base()
	return b.lightened(0.03) if is_dark() else b.darkened(0.03)

static func border() -> Color:
	var b := base()
	return b.lightened(0.16) if is_dark() else b.darkened(0.16)

static func border_strong() -> Color:
	var b := base()
	return b.lightened(0.24) if is_dark() else b.darkened(0.24)

static func text() -> Color:
	return _font_color()

static func muted() -> Color:
	var t := text()
	return Color(t.r, t.g, t.b, 0.62)

static func _font_color() -> Color:
	var t := _theme()
	if t and t.has_color("font_color", "Label"):
		return t.get_color("font_color", "Label")
	return Color(0.84, 0.85, 0.87)

## Editor icon by name, or null when unavailable (outside the editor).
static func icon(name: String) -> Texture2D:
	var t := _theme()
	if t and t.has_icon(name, "EditorIcons"):
		return t.get_icon(name, "EditorIcons")
	return null

static func rounded(bg: Color, radius: int, margin_h: int = 0, margin_v: int = 0,
		border_color: Color = Color(0, 0, 0, 0), border_width: int = 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	s.content_margin_left = margin_h
	s.content_margin_right = margin_h
	s.content_margin_top = margin_v
	s.content_margin_bottom = margin_v
	if border_width > 0:
		s.border_color = border_color
		s.set_border_width_all(border_width)
	s.anti_aliasing = true
	return s

## Flat icon-only button with a subtle hover background. Falls back to `fallback_text`
## when the editor icon is missing.
static func icon_button(icon_name: String, tooltip: String, fallback_text: String = "") -> Button:
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tooltip
	var tex := icon(icon_name)
	if tex:
		b.icon = tex
	else:
		b.text = fallback_text if not fallback_text.is_empty() else tooltip
	b.custom_minimum_size = Vector2(26, 26)
	b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("hover", rounded(surface(), 5, 4, 2))
	b.add_theme_stylebox_override("pressed", rounded(border(), 5, 4, 2))
	b.add_theme_color_override("icon_normal_color", muted())
	b.add_theme_color_override("icon_hover_color", text())
	b.add_theme_color_override("font_color", muted())
	b.add_theme_color_override("font_hover_color", text())
	return b

## Small round dot that marks the start of an assistant turn.
static func dot(color: Color, size: int = 7) -> Control:
	var p := Panel.new()
	p.custom_minimum_size = Vector2(size, size)
	p.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	p.add_theme_stylebox_override("panel", rounded(color, size))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p

## The script editor's monospace font, so code blocks match the editor.
static func code_font() -> Font:
	var t := _theme()
	if t and t.has_font("source", "EditorFonts"):
		return t.get_font("source", "EditorFonts")
	return null

## Inline `code` spans: a soft tint of the accent that stays readable on the theme.
static func inline_code_color() -> Color:
	return ACCENT.lightened(0.3) if is_dark() else ACCENT.darkened(0.3)

## Error accent: the editor's error color, else a soft red.
static func error_color() -> Color:
	return _editor_color("error_color", Color(1.0, 0.47, 0.42))
