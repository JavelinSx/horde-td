# Надмирье (стратегический слой): планета с гексами — обзор и приказы игрока.
# Состояние читает из Game.core (StrategyCore), приказы отдаёт его методами;
# геометрия сферы/гексов — через PlanetSurface и LowPoly, вход в бой/клетку — через Game.
extends Node3D

const TYPES := ["warrior", "archer", "cavalry", "spearman", "knight", "golem", "berserk", "necromancer", "catapult"]
const R := 100.0

var _info: Label
var _log: Label
var _top: Label
var _view_btn: Button
var _enter_btn: Button
var _attack_btn: Button
var _banner: Label
var _counts: Dictionary = {"warrior": 20}
var _count_lbls: Dictionary = {}
var _attack_mode := false
var _transfer_mode := false
var _ally_btn: Button
var _peace_btn: Button
var _war_btn: Button
var _scout_btn: Button
var _transfer_btn: Button
var _selected: Cell = null
var _refresh := 0.0
var _yaw := 0.0
var _pitch := 0.0
var _cam_dist := 420.0
var _drag_pos := Vector2.ZERO
var _dragging := false
var _held := false
var _moved := false
var _cam: Camera3D
var _planet: Node3D
var _hex_fill: MeshInstance3D
var _hex_line: MeshInstance3D
var _fill_cols: Array[Color] = []
var _line_cols: Array[Color] = []
var _forts: MultiMeshInstance3D
var _overlay: Control
var _bg_tex: ImageTexture
# Анимация входа в гекс: доворот планеты центром гекса к камере + быстрый зум + затемнение.
var _fade: ColorRect
var _fade_out: float = -1.0
var _tr_cell: Cell = null
var _tr_use_battle: bool = false
var _tr_t: float = 0.0
var _tr_b0 := Basis.IDENTITY
var _tr_b1 := Basis.IDENTITY
var _tr_d0: float = 0.0
const TR_ROT := 0.55
const TR_ZOOM := 0.9
const TR_FADE := 0.3
const TR_END_DIST := 108.0
const FADE_OUT_TIME := 0.5


# Прозрачный 2D-слой поверх 3D: рисует подписи гарнизонов (см. _draw_labels).
class Overlay extends Control:
	var ow: Node3D

	func _draw() -> void:
		ow._draw_labels(self)


# Сборка сцены: окружение/свет, сфера планеты с атмосферой, гексы, форты и весь UI.
func _ready() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_CANVAS
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.70, 0.68, 0.62)
	env.ambient_light_energy = 1.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.light_color = Color(1.0, 0.95, 0.88)
	sun.light_energy = 1.6
	add_child(sun)
	sun.look_at_from_position(Vector3(-160, -120, 180), Vector3.ZERO, Vector3.UP)
	_cam = Camera3D.new()
	_cam.fov = 35.0
	_cam.position = Vector3(0, 0, _cam_dist)
	add_child(_cam)
	_cam.make_current()
	var bg_layer := CanvasLayer.new()
	bg_layer.layer = -1
	add_child(bg_layer)
	_bg_tex = _make_bg()
	var bg := TextureRect.new()
	bg.texture = _bg_tex
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg_layer.add_child(bg)
	_planet = Node3D.new()
	add_child(_planet)
	var sphere := MeshInstance3D.new()
	sphere.mesh = LowPoly.faceted_sphere(R, 48, 64, Callable(self, "_planet_color"))
	var sm := StandardMaterial3D.new()
	sm.vertex_color_use_as_albedo = true
	sm.roughness = 1.0
	sm.metallic = 0.0
	sm.cull_mode = BaseMaterial3D.CULL_DISABLED
	sphere.material_override = sm
	_planet.add_child(sphere)
	var atmo := MeshInstance3D.new()
	var am := SphereMesh.new()
	am.radius = R * 1.035
	am.height = R * 2.07
	am.radial_segments = 64
	am.rings = 32
	atmo.mesh = am
	var ash := Shader.new()
	ash.code = "shader_type spatial;\nrender_mode blend_add, depth_draw_opaque, cull_disabled, unshaded;\nvoid fragment() {\n\tfloat f = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 3.0);\n\tALBEDO = vec3(0.94, 0.90, 0.82);\n\tALPHA = f * 0.2;\n}\n"
	var asm := ShaderMaterial.new()
	asm.shader = ash
	atmo.material_override = asm
	_planet.add_child(atmo)
	_hex_fill = MeshInstance3D.new()
	_hex_fill.material_override = _hex_mat()
	_planet.add_child(_hex_fill)
	_hex_line = MeshInstance3D.new()
	_hex_line.material_override = _hex_mat()
	_planet.add_child(_hex_line)
	_forts = _make_multimesh(BoxMesh.new(), false)
	(_forts.material_override as StandardMaterial3D).albedo_color = UiTheme.AMBER
	_planet.add_child(_forts)
	_rebuild_instances()
	var ui_layer := CanvasLayer.new()
	ui_layer.layer = 10
	add_child(ui_layer)
	_overlay = Overlay.new()
	_overlay.ow = self
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui_layer.add_child(_overlay)
	var ui := Control.new()
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui_layer.add_child(ui)
	var top_plate := PanelContainer.new()
	top_plate.position = Vector2(12, 8)
	top_plate.add_theme_stylebox_override("panel", UiTheme._box(UiTheme.PANEL, UiTheme.CYAN))
	ui.add_child(top_plate)
	_top = Label.new()
	_top.add_theme_font_size_override("font_size", 12)
	top_plate.add_child(_top)
	var plate := PanelContainer.new()
	plate.anchor_left = 1.0
	plate.anchor_right = 1.0
	plate.offset_left = -380.0
	plate.offset_right = -16.0
	plate.offset_top = 48.0
	plate.offset_bottom = 710.0
	plate.add_theme_stylebox_override("panel", UiTheme._box(UiTheme.PANEL, UiTheme.CYAN))
	ui.add_child(plate)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	plate.add_child(sc)
	var panel := VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(panel)
	_info = Label.new()
	_info.add_theme_font_size_override("font_size", 10)
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(340, 120)
	panel.add_child(_info)
	for tid in TYPES:
		var row := HBoxContainer.new()
		panel.add_child(row)
		var nl := Label.new()
		nl.text = Balance.unit_defs[Battle.type_idx(tid)].display_name
		nl.add_theme_font_size_override("font_size", 10)
		nl.custom_minimum_size = Vector2(110, 0)
		row.add_child(nl)
		for d in [-10, -1, 1, 10]:
			var b := Button.new()
			b.text = "%+d" % d
			b.add_theme_font_size_override("font_size", 10)
			b.pressed.connect(_on_count.bind(tid, d))
			row.add_child(b)
		var cl := Label.new()
		cl.add_theme_font_size_override("font_size", 10)
		cl.custom_minimum_size = Vector2(40, 0)
		row.add_child(cl)
		_count_lbls[tid] = cl
	_attack_btn = Button.new()
	_attack_btn.text = "Атака: выкл"
	_attack_btn.add_theme_font_size_override("font_size", 10)
	_attack_btn.pressed.connect(_on_attack_mode)
	panel.add_child(_attack_btn)
	_view_btn = Button.new()
	_view_btn.text = "Смотреть бой"
	_view_btn.pressed.connect(_on_view)
	panel.add_child(_view_btn)
	_enter_btn = Button.new()
	_enter_btn.text = "Войти в гекс (карта)"
	_enter_btn.pressed.connect(_on_enter)
	panel.add_child(_enter_btn)
	var diplo := HBoxContainer.new()
	panel.add_child(diplo)
	_ally_btn = Button.new()
	_ally_btn.text = "Союз"
	_ally_btn.pressed.connect(_on_diplo.bind("ally"))
	diplo.add_child(_ally_btn)
	_peace_btn = Button.new()
	_peace_btn.text = "Мир"
	_peace_btn.pressed.connect(_on_diplo.bind("peace"))
	diplo.add_child(_peace_btn)
	_war_btn = Button.new()
	_war_btn.text = "Война"
	_war_btn.pressed.connect(_on_diplo.bind("war"))
	diplo.add_child(_war_btn)
	_scout_btn = Button.new()
	_scout_btn.text = "Разведка (20з)"
	_scout_btn.pressed.connect(_on_scout)
	panel.add_child(_scout_btn)
	_transfer_btn = Button.new()
	_transfer_btn.text = "Перевод: выкл"
	_transfer_btn.add_theme_font_size_override("font_size", 10)
	_transfer_btn.pressed.connect(_on_transfer_mode)
	panel.add_child(_transfer_btn)
	var legend := Label.new()
	legend.add_theme_font_size_override("font_size", 10)
	legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var lt := "Расы: "
	for f in Game.core.factions:
		lt += "%s (%s)  " % [f.country, f.res_focus]
	legend.text = lt
	panel.add_child(legend)
	_log = Label.new()
	_log.add_theme_font_size_override("font_size", 10)
	_log.add_theme_color_override("font_color", UiTheme.MOSS)
	_log.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_log.custom_minimum_size = Vector2(340, 80)
	_log.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	panel.add_child(_log)
	_banner = Label.new()
	_banner.add_theme_font_size_override("font_size", 24)
	_banner.anchor_left = 0.5
	_banner.anchor_top = 0.0
	_banner.anchor_right = 0.5
	_banner.offset_left = -300.0
	_banner.offset_right = 300.0
	_banner.offset_top = 60.0
	_banner.offset_bottom = 110.0
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.visible = false
	ui.add_child(_banner)
	var fade_layer := CanvasLayer.new()
	fade_layer.layer = 60
	add_child(fade_layer)
	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	fade_layer.add_child(_fade)
	if Game.pending_fade == "white":
		_fade.color = Color(1, 1, 1, 1)
		_fade_out = FADE_OUT_TIME
	Game.pending_fade = ""
	if "--demo-enter" in OS.get_cmdline_user_args():
		Game.set_map_focus(Game.core.start_cells[0])
		get_tree().create_timer(5.0).timeout.connect(func() -> void: _start_enter(Game.core.start_cells[0], false))
	_refresh_hud()


# MultiMesh для множества одинаковых объектов (форты) — один вызов отрисовки.
func _make_multimesh(mesh: Mesh, colors: bool) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = colors
	mm.mesh = mesh
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	return mi


func _hex_mat() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


# Треугольник с нормалью наружу сферы: если нормаль смотрит внутрь — меняем обход вершин.
func _tri_out(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	var n := (b - a).cross(c - a)
	# Нормаль должна смотреть от центра сферы (точка a лежит на сфере).
	if n.dot(a) < 0.0:
		var tmp := b
		b = c
		c = tmp
		n = -n
	n = n.normalized()
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(b)
	st.set_normal(n)
	st.add_vertex(c)


# Пересборка меша гексов (заливка + контур) по текущим цветам; вызывается периодически в _process.
# Геометрия — углы клеток сферической сетки (гексы и 12 пятиугольников), вся планета.
func _rebuild_hex_mesh() -> void:
	var cells := Game.core.cells
	var grid := Game.core.grid
	var sf := SurfaceTool.new()
	sf.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sl := SurfaceTool.new()
	sl.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in cells.size():
		var cd := grid.centers[i]
		var ctr := cd * (R + 0.4)
		var outer: Array[Vector3] = []
		var inner: Array[Vector3] = []
		var corn: Array[Vector3] = []
		for cv in grid.corners[i]:
			corn.append(cv * (R + 0.4))
			outer.append((cd + (cv - cd) * 1.05).normalized() * (R + 0.6))
			inner.append((cd + (cv - cd) * 0.90).normalized() * (R + 0.6))
		var n := corn.size()
		for k in n:
			var k2 := (k + 1) % n
			_tri_out(sf, ctr, corn[k], corn[k2], _fill_cols[i])
			_tri_out(sl, outer[k], outer[k2], inner[k2], _line_cols[i])
			_tri_out(sl, outer[k], inner[k2], inner[k], _line_cols[i])
	_hex_fill.mesh = sf.commit()
	_hex_line.mesh = sl.commit()


# Цвет вершины сферы: биом ближайшей клетки + деталь 3D-шума PlanetSurface.
func _planet_color(dir: Vector3) -> Color:
	var planet := Game.core.planet
	var biome := Game.core.cell_at_dir(dir).biome
	var detail := planet.noise_at_dir(dir)
	match biome:
		PlanetSurface.Biome.SHORE:
			return Color(0.788, 0.690, 0.541)
		PlanetSurface.Biome.LAND:
			return Color(0.486, 0.604 + 0.06 * detail, 0.314)
		PlanetSurface.Biome.RUIN:
			return Color(0.545, 0.545, 0.518)
	return Color(0.306, 0.490, 0.549)


# Касательный базис в точке сферы — чтобы ставить форты «стоя» на поверхности.
func _tangent(dir: Vector3) -> Basis:
	var z := dir
	var x := Vector3.UP.cross(z)
	if x.length_squared() < 1e-6:
		x = Vector3.RIGHT
	x = x.normalized()
	var y := z.cross(x).normalized()
	return Basis(x, y, z)


# Расстановка инстансов фортов по клеткам и пересборка цветов/меша гексов.
func _rebuild_instances() -> void:
	var cells := Game.core.cells
	var fort_cells: Array[Cell] = []
	for c in cells:
		if c.has_fortress():
			fort_cells.append(c)
	_forts.multimesh.instance_count = fort_cells.size()
	for i in fort_cells.size():
		var dir := Game.core.grid.centers[fort_cells[i].id]
		var b := _tangent(dir)
		_forts.multimesh.set_instance_transform(i, Transform3D(b.scaled(Vector3(3.5, 4.8, 3.5)), dir * (R + 2.4)))
	_update_colors()
	_rebuild_hex_mesh()


# Цвета гексов: владелец, туман войны (info_visible), мигание выбора и идущего боя.
func _update_colors() -> void:
	var cells := Game.core.cells
	var blink := int(Game.core.time * 2.0) % 2 == 0
	_fill_cols.resize(cells.size())
	_line_cols.resize(cells.size())
	for i in cells.size():
		var c := cells[i]
		var vis := Game.core.info_visible(c)
		var fill: Color
		var line: Color
		if c.biome == PlanetSurface.Biome.OCEAN:
			fill = Color(0.306, 0.490, 0.549, 0.30)
			line = Color(0.31, 0.49, 0.55, 0.8)
		else:
			var fcol := UiTheme.DEAD if c.owner < 0 else Game.core.factions[c.owner].color
			if c.owner >= 0:
				fill = fcol.darkened(0.2)
				fill.a = 0.10 if vis else 0.06
			else:
				fill = Color(0, 0, 0, 0)
			line = fcol if vis else fcol.darkened(0.3)
			line.a = 0.8
		if c == _selected:
			line = UiTheme.CYAN if blink else Color.WHITE
		elif c.battle != null and blink:
			line = UiTheme.MAGENTA
		_fill_cols[i] = fill
		_line_cols[i] = line


# LOD2: лёгкие 2D-маркеры групп войск (стиль стратегических иконок SupCom) —
# значок гарнизона в цвете расы + численность, пульсирующее кольцо идущего боя.
# Только видимые клетки передней полусферы в пределах экрана; рисуется в CanvasLayer.
func _draw_labels(ci: Control) -> void:
	var font := UiTheme.pixel_font()
	var grid := Game.core.grid
	for c in Game.core.cells:
		var vis := Game.core.info_visible(c)
		var has_gar := c.owner >= 0 and vis and c.garrison_total() > 0
		var has_battle := c.battle != null and vis
		if not has_gar and not has_battle:
			continue
		var dirw := _planet.basis * grid.centers[c.id]
		if dirw.z < 0.25:
			continue
		var sp := _cam.unproject_position(dirw * (R + 1.0))
		if sp.x < -20 or sp.y < -20 or sp.x > ci.size.x + 20 or sp.y > ci.size.y + 20:
			continue
		var mp := sp + Vector2(0, 6)
		if has_gar:
			var col := Game.core.factions[c.owner].color
			ci.draw_circle(mp, 9.0, Color(col.r, col.g, col.b, 0.85))
			ci.draw_string(font, sp + Vector2(-8, 12), str(c.garrison_total()), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, UiTheme.TEXT)
		if has_battle:
			var pulse := 0.5 + 0.5 * sin(Game.core.time * 6.0)
			ci.draw_arc(mp, 13.0, 0.0, TAU, 24, UiTheme.MAGENTA.lerp(Color.WHITE, pulse * 0.4), 2.0)


# Поворот планеты (WASD/перетаскивание); HUD и меш гексов обновляются с троттлингом 5 Гц.
func _process(delta: float) -> void:
	if _fade_out >= 0.0:
		_fade_out -= delta
		_fade.color = Color(1, 1, 1, clampf(_fade_out / FADE_OUT_TIME, 0.0, 1.0))
		if _fade_out <= 0.0:
			_fade_out = -1.0
			_fade.color = Color(1, 1, 1, 0)
	if _tr_cell != null:
		_tr_t += delta
		var rt := clampf(_tr_t / TR_ROT, 0.0, 1.0)
		_planet.basis = _tr_b0.slerp(_tr_b1, rt * rt * (3.0 - 2.0 * rt))
		var zt := clampf(_tr_t / TR_ZOOM, 0.0, 1.0)
		_cam_dist = lerpf(_tr_d0, TR_END_DIST, zt * zt)
		_cam.position = Vector3(0, 0, _cam_dist)
		_fade.color = Color(0, 0, 0, clampf((_tr_t - (TR_ZOOM - TR_FADE)) / TR_FADE, 0.0, 1.0))
		if _tr_t >= TR_ZOOM:
			Game.pending_fade = "black"
			if _tr_use_battle:
				Game.view_battle(_tr_cell.battle, _tr_cell.battle.defender == Game.core.player_id())
			else:
				Game.view_cell(_tr_cell)
		return
	var rot := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W):
		rot.y += 1
	if Input.is_physical_key_pressed(KEY_S):
		rot.y -= 1
	if Input.is_physical_key_pressed(KEY_A):
		rot.x += 1
	if Input.is_physical_key_pressed(KEY_D):
		rot.x -= 1
	_yaw += rot.x * 1.2 * delta
	_pitch = clampf(_pitch + rot.y * 1.2 * delta, -1.1, 1.1)
	_planet.basis = Basis(Vector3.RIGHT, _pitch) * Basis(Vector3.UP, _yaw)
	_cam.position = Vector3(0, 0, _cam_dist)
	_refresh -= delta
	if _refresh <= 0.0:
		_refresh = 0.2
		_refresh_hud()
		_rebuild_hex_mesh()
	_update_colors()
	_overlay.queue_redraw()


# ЛКМ: клик отличается от перетаскивания порогом 6 px; колесо — зум камеры.
func _unhandled_input(event: InputEvent) -> void:
	if _tr_cell != null:
		return
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_drag_pos = event.position
				_dragging = true
				_held = true
				_moved = false
			else:
				_dragging = false
				if _held and not _moved:
					_click(event.position)
				_held = false
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_cam_dist = clampf(_cam_dist / 1.15, 260.0, 700.0)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_cam_dist = clampf(_cam_dist * 1.15, 260.0, 700.0)
	elif event is InputEventMouseMotion and _dragging:
		if event.position.distance_to(_drag_pos) > 6.0:
			_moved = true
		if _moved:
			_yaw += event.relative.x * 0.005
			_pitch = clampf(_pitch + event.relative.y * 0.005, -1.1, 1.1)


# Клик по гексу: приоритет режимов — перевод, затем атака, иначе просто выбор клетки.
func _click(pos: Vector2) -> void:
	var c := _cell_at(pos)
	if c == null:
		return
	if _transfer_mode and _selected != null and _selected.owner == Game.core.player_id():
		if c.owner == Game.core.player_id() and c != _selected and _selected.is_adjacent(c):
			var send: Dictionary = {}
			for tid in _counts:
				if int(_counts[tid]) > 0:
					send[tid] = int(_counts[tid])
			if Game.core.transfer(_selected, c, send):
				_transfer_mode = false
				_transfer_btn.text = "Перевод: выкл"
				_refresh_hud()
				return
	if _attack_mode and _selected != null and _selected.owner == Game.core.player_id():
		var send: Dictionary = {}
		for tid in _counts:
			if int(_counts[tid]) > 0:
				send[tid] = int(_counts[tid])
		if Game.core.order_attack(_selected, c, send):
			_attack_mode = false
			_attack_btn.text = "Атака: выкл"
			_refresh_hud()
			return
	_selected = c
	Game.note_visit(c.id, 1.0)
	Game.set_map_focus(c)
	for tid in TYPES:
		_counts[tid] = mini(int(_counts.get(tid, 0)), int(c.garrison.get(tid, 0)))
	_refresh_hud()


# Луч из камеры -> пересечение со сферой -> обратная проекция в координаты гекса.
func _cell_at(pos: Vector2) -> Cell:
	var ro := _cam.project_ray_origin(pos)
	var rd := _cam.project_ray_normal(pos)
	var b := ro.dot(rd)
	var cc := ro.length_squared() - R * R
	var disc := b * b - cc
	if disc < 0.0:
		return null
	var t := -b - sqrt(disc)
	if t < 0.0:
		return null
	var q := ro + rd * t
	var dir := _planet.basis.inverse() * q.normalized()
	if dir.z < 0.05:
		return null
	return Game.core.cell_at_dir(dir)


# Процедурный космический фон: шумовые туманности + звёзды, дизеринг шахматкой.
func _make_bg() -> ImageTexture:
	var w := 400
	var h := 225
	var bytes := PackedByteArray()
	bytes.resize(w * h * 4)
	var n := FastNoiseLite.new()
	n.seed = 11
	n.frequency = 0.012
	n.fractal_octaves = 3
	for y in h:
		for x in w:
			var neb := n.get_noise_2d(x, y)
			var r := 0.043
			var g := 0.055
			var b := 0.078
			var dith := 1.0 if (x + y) % 2 == 0 else 0.6
			if neb > 0.20:
				var k := (neb - 0.20) * dith
				r += 0.30 * k
				g += 0.10 * k
				b += 0.42 * k
			elif neb < -0.25:
				var k2 := (-neb - 0.25) * dith
				r += 0.06 * k2
				g += 0.26 * k2
				b += 0.34 * k2
			var i := (y * w + x) * 4
			bytes[i] = int(clampf(r, 0.0, 1.0) * 255)
			bytes[i + 1] = int(clampf(g, 0.0, 1.0) * 255)
			bytes[i + 2] = int(clampf(b, 0.0, 1.0) * 255)
			bytes[i + 3] = 255
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 160:
		var sx := rng.randi() % w
		var sy := rng.randi() % h
		var sb := 0.45 + rng.randf() * 0.55
		var si := (sy * w + sx) * 4
		bytes[si] = int(sb * 235)
		bytes[si + 1] = int(sb * 240)
		bytes[si + 2] = int(sb * 255)
	return ImageTexture.create_from_image(Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, bytes))


func _on_count(tid: String, d: int) -> void:
	var maxc := int(_selected.garrison.get(tid, 0)) if _selected != null else 0
	_counts[tid] = clampi(int(_counts.get(tid, 0)) + d, 0, maxc)
	_refresh_hud()


func _on_attack_mode() -> void:
	_attack_mode = not _attack_mode
	_attack_btn.text = "Атака: вкл — клик по соседнему" if _attack_mode else "Атака: выкл"


func _on_transfer_mode() -> void:
	_transfer_mode = not _transfer_mode
	_transfer_btn.text = "Перевод: вкл — свой -> соседний" if _transfer_mode else "Перевод: выкл"


func _on_diplo(action: String) -> void:
	if _selected != null and _selected.owner >= 0:
		Game.core.player_diplomacy(_selected.owner, action)
		_refresh_hud()


func _on_scout() -> void:
	if _selected != null:
		Game.core.scout(_selected)
		_refresh_hud()


func _on_enter() -> void:
	if _selected != null:
		_start_enter(_selected, false)


# Вход в бой: управление даётся, только если игрок — обороняющийся.
func _on_view() -> void:
	if _selected != null and _selected.battle != null:
		_start_enter(_selected, true)


# Кинематографичный вход: планета доворачивается центром гекса к камере (кратчайшая
# дуга), камера быстро ныряет к поверхности, экран уходит в чёрный — затем сцена гекса.
func _start_enter(c: Cell, use_battle: bool) -> void:
	if _tr_cell != null or c == null:
		return
	_tr_cell = c
	_tr_use_battle = use_battle
	_tr_t = 0.0
	_tr_b0 = _planet.basis
	var w := (_tr_b0 * Game.core.grid.centers[c.id]).normalized()
	_tr_b1 = Basis(Quaternion(w, Vector3(0, 0, 1))) * _tr_b0
	_tr_d0 = _cam_dist


# HUD: строка планеты, панель выбранного гекса, доступность кнопок, лог и баннер победы/поражения.
func _refresh_hud() -> void:
	var pid := Game.core.player_id()
	var f := Game.core.factions[pid]
	var ore_txt := ""
	for k in f.ores:
		ore_txt += " %s:%d" % [k, int(f.ores[k])]
	_top.text = "Планета · гексов %d · время %05.1f · %s · XP %d ·%s" % [Game.core.cells.size(), Game.core.time, f.country, int(f.gold), ore_txt]
	for tid in TYPES:
		_count_lbls[tid].text = str(int(_counts.get(tid, 0)))
	if _selected == null:
		_info.text = "Выберите гекс (ЛКМ), поворот — перетаскивание/WASD, зум — колесо.\nСвой гекс: задайте количество воинов по типам, включите режим атаки и кликните соседний гекс."
		_view_btn.disabled = true
		_enter_btn.disabled = true
		_ally_btn.disabled = true
		_peace_btn.disabled = true
		_war_btn.disabled = true
		_scout_btn.disabled = true
	else:
		var c := _selected
		var owner_name := "нейтралы" if c.owner < 0 else Game.core.factions[c.owner].country
		var st := ""
		for s in c.structures:
			var btxt := ""
			for b in s.buildings:
				btxt += " %s Lv%d%s" % [b.def.display_name, b.level, "" if b.ready() else "(строится)"]
			st += "\n  %s [%s] %d/%d HP%s%s" % ["крепость" if s.kind == CellStructure.Kind.FORTRESS else "аванпост", "нейтр." if s.owner < 0 else Game.core.factions[s.owner].country, int(s.hp), int(s.max_hp), " РУИНЫ" if s.ruined else "", btxt]
		var bt := "нет"
		if c.battle != null:
			bt = "%s атакует (%s, %s)" % [Game.core.factions[c.battle.attacker].country, "полный бой" if c.battle.mode == Battle.Mode.FULL else "абстрактно", "идёт" if c.battle.phase == Battle.Phase.RUNNING else "завершён"]
		var wars := ""
		if c.owner >= 0:
			for oid in Game.core.factions[c.owner].relations:
				if Game.core.factions[c.owner].relations[oid] == "war":
					wars += " %s" % Game.core.factions[oid].country
		var visible_info := Game.core.info_visible(c)
		var gar := ""
		if visible_info:
			for tid in c.garrison:
				gar += " %s:%d" % [tid, int(c.garrison[tid])]
		else:
			gar = " ??? (разведка)"
		var neutral_txt := ""
		if c.owner < 0 and visible_info:
			neutral_txt = "\nНейтральные группы: %d воинов на аванпостах" % c.standing_garrison()
		var rel_txt := ""
		if c.owner >= 0 and c.owner != pid:
			rel_txt = "\nОтношения: %s" % Game.core.factions[pid].relation_to(c.owner)
		_ally_btn.disabled = c.owner < 0 or c.owner == pid or Game.core.factions[pid].relation_to(c.owner) != "peace"
		_peace_btn.disabled = c.owner < 0 or c.owner == pid or Game.core.factions[pid].relation_to(c.owner) != "war"
		_war_btn.disabled = c.owner < 0 or c.owner == pid or Game.core.factions[pid].relation_to(c.owner) == "war"
		_scout_btn.disabled = visible_info or f.gold < 20
		var res_txt := ", ".join(PackedStringArray(c.resource_types)) if not c.resource_types.is_empty() else c.ore_type
		_info.text = "Гекс (%d,%d)\nПоверхность: %s\nВладелец: %s%s\nГарнизон:%s%s\nРесурсы: %s (%.1f мат./с) + XP %.1f/с\nСтруктуры:%s\nБой: %s\nВойны владельца:%s" % [c.coord.x, c.coord.y, PlanetSurface.NAMES[c.biome], owner_name, rel_txt, gar if gar != "" else " пусто", neutral_txt, res_txt, c.income_ore(), c.income_gold(), st, bt, wars if wars != "" else " нет"]
		_view_btn.disabled = c.battle == null
		_view_btn.text = "В оборону" if c.battle != null and c.battle.defender == pid else "Смотреть бой"
		_enter_btn.disabled = c.biome == PlanetSurface.Biome.OCEAN
	var lines: Array[String] = []
	var ev := Game.core.events
	for i in range(maxi(0, ev.size() - 8), ev.size()):
		lines.append(ev[i])
	_log.text = "\n".join(lines)
	_banner.visible = Game.core.victory or Game.core.defeat
	if Game.core.victory:
		_banner.text = "ПЛАНЕТА ЗАХВАЧЕНА: %s" % Game.core.factions[pid].country
	elif Game.core.defeat:
		_banner.text = "ПОРАЖЕНИЕ: раса потеряла все клетки"
