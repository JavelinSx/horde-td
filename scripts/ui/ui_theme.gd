# Единая UI-тема: палитра (тёплые «деревянно-янтарные» тона) и стиль-боксы панелей/кнопок.
# Ставится на корень SceneTree из Game; панели в сценах берут UiTheme._box напрямую.
class_name UiTheme
extends RefCounted

const SPACE := Color("F0EAE1")
const PANEL := Color("26221C")
const PANEL2 := Color("332E26")
const CYAN := Color("8A6B4A")
const MAGENTA := Color("A6503C")
const AMBER := Color("B08040")
const GREEN := Color("4DFF88")   # цвет расы игрока (всегда зелёный, см. StrategyCore.new_game)
const STEEL := Color("9FB4C8")
const VIOLET := Color("C86BFF")
const GOLD := Color("FFC857")
const DEAD := Color("6E685E")
const TEXT := Color("E8E2D6")
const BORDER := Color("8A6B4A")
const MOSS := Color("7FBF8A")


static var _font: Font


# Кэшированный системный шрифт — без внешних ассетов.
static func pixel_font() -> Font:
	if _font == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(["Segoe UI", "Noto Sans", "Arial"])
		f.font_weight = 400
		_font = f
	return _font


# Плоская панель с рамкой 1 px и скруглением 2 px — базовый стиль всех панелей/кнопок.
static func _box(bg: Color, border: Color, mh: int = 8, mv: int = 8) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(1)
	s.set_corner_radius_all(2)
	s.content_margin_left = mh
	s.content_margin_right = mh
	s.content_margin_top = mv
	s.content_margin_bottom = mv
	return s


# Тема для стандартных контролов: шрифт, цвета, состояния кнопок, скроллбары.
static func build() -> Theme:
	var t := Theme.new()
	t.default_font = pixel_font()
	t.default_font_size = 14
	t.set_color("font_color", "Label", TEXT)
	t.set_constant("line_spacing", "Label", 2)
	t.set_stylebox("panel", "Panel", _box(PANEL, BORDER))
	t.set_stylebox("panel", "PanelContainer", _box(PANEL, BORDER))
	t.set_stylebox("panel", "ScrollContainer", StyleBoxEmpty.new())
	t.set_stylebox("normal", "Button", _box(PANEL2, BORDER, 6, 6))
	t.set_stylebox("hover", "Button", _box(PANEL, CYAN, 6, 6))
	t.set_stylebox("pressed", "Button", _box(PANEL2, CYAN, 6, 6))
	t.set_stylebox("disabled", "Button", _box(PANEL2, DEAD, 6, 6))
	t.set_stylebox("focus", "Button", _box(PANEL, AMBER, 6, 6))
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", CYAN)
	t.set_color("font_pressed_color", "Button", CYAN)
	t.set_color("font_disabled_color", "Button", DEAD)
	t.set_color("font_focus_color", "Button", TEXT)
	t.set_constant("separation", "VBoxContainer", 4)
	t.set_constant("separation", "HBoxContainer", 4)
	t.set_constant("separation", "GridContainer", 4)
	t.set_stylebox("scroll", "VScrollBar", _box(PANEL2, PANEL2, 0, 0))
	t.set_stylebox("grabber", "VScrollBar", _box(BORDER, BORDER, 0, 0))
	t.set_stylebox("grabber_pressed", "VScrollBar", _box(GREEN, GREEN, 0, 0))
	t.set_stylebox("scroll", "HScrollBar", _box(PANEL2, PANEL2, 0, 0))
	t.set_stylebox("grabber", "HScrollBar", _box(BORDER, BORDER, 0, 0))
	return t


static var _installed := false


# Однократная установка темы на корень дерева сцен (наследуется всем UI).
static func install(tree: SceneTree) -> void:
	if tree.root.theme == null:
		tree.root.theme = build()
	_installed = true
