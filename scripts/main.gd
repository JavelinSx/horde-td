# Сцена боя/осмотра клетки (тактический слой): связывает симуляцию UnitSim с 3D и HUD.
# Бой берётся из Game.viewed_battle; экономика и приказы идут через Game.core,
# юниты рисует HordeRenderer, камеру ведёт CameraRig, возврат в надмирье — Game.to_overworld.
extends Node3D

const HIRE_TYPES := ["warrior", "archer", "cavalry", "spearman", "knight", "golem", "berserk", "necromancer", "catapult"]
# Параллельные массивы кнопок: расовый фильтр построек и ростер найма игрока.
var _build_ids: Array = []
var _hire_ids: Array = []
const PALETTE := [
	Color("4DFF88"),
	Color("2BC46A"),
	Color("79FFB0"),
	Color("9FB4C8"),
	Color("FFC857"),
]

var sim: UnitSim
var map: GameMap
var battle: Battle
var _pools: Array = [[], []]
var _sim_stage := -1
var _sim_step := -1
var _volley_mm: MultiMeshInstance3D
var _pool_idx := [0, 0]
var _template_btns: Array[Button] = []
var _split_btn: Button
var _return_btn: Button
# Анимация выхода: быстрый вылет камеры + белые облака, затем надмирье.
var _exit_t: float = -1.0
var _exit_d0: float = 0.0
var _fade: ColorRect
var _fade_in: float = -1.0
const EXIT_TIME := 0.7
const FADE_IN_TIME := 0.45

@onready var stats_label: Label = $HUD/Panel/Box/Stats
@onready var army_label: Label = $HUD/Panel/Box/ArmyInfo
@onready var wave_label: Label = $HUD/Panel/Box/WaveInfo
@onready var center_msg: Label = $HUD/CenterMsg
@onready var renderer: HordeRenderer = $HordeRenderer
@onready var marker: MeshInstance3D = $SelectionMarker
@onready var cam: Camera3D = $CameraRig/Camera3D


# Привязка к бою из Game, сборка пулов эффектов, UI команд/экономики и визуала карты.
func _ready() -> void:
	battle = Game.viewed_battle
	if battle == null:
		push_error("Battle view opened without a battle")
		Game.to_overworld()
		return
	sim = battle.sim
	map = battle.map
	$HUD/Panel.add_theme_stylebox_override("panel", UiTheme._box(UiTheme.PANEL, UiTheme.CYAN))
	$Sun.rotation_degrees = Vector3(-52.0, -35.0, 0.0)
	renderer.sim = sim
	renderer.map = map
	# Залповые снаряды сим-агрегации: один инстанс на снаряд, дуга параболой.
	_volley_mm = MultiMeshInstance3D.new()
	var vmm := MultiMesh.new()
	vmm.transform_format = MultiMesh.TRANSFORM_3D
	vmm.use_colors = true
	var vsm := SphereMesh.new()
	vsm.radius = 0.18
	vsm.height = 0.36
	vsm.radial_segments = 6
	vsm.rings = 4
	vmm.mesh = vsm
	_volley_mm.multimesh = vmm
	var vmat := StandardMaterial3D.new()
	vmat.vertex_color_use_as_albedo = true
	vmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_volley_mm.material_override = vmat
	_volley_mm.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_volley_mm)
	# Stress: риг над главным кластером гарнизоа, иначе пролёт камеры висит
	# над пустым центром клетки и ближняя ступень LOD не набирается.
	if Game.stress_models > 0 and sim.armies.size() > 0:
		var anchor: Vector2 = sim.armies[0].anchor
		$CameraRig.global_position = Vector3(anchor.x, 0.0, anchor.y)
	_apply_map_visuals()
	var cm := CylinderMesh.new()
	cm.height = 0.08
	cm.radial_segments = 48
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.2, 0.9, 0.4, 0.25)
	cm.material = mat
	marker.mesh = cm
	for t in 2:
		for k in 4:
			_pools[t].append(_make_pool(t))
	_build_command_ui()
	_build_structure_visuals()
	_build_econ_ui()
	_build_tower_visuals()
	if Game.control_enabled and sim.armies.size() > 0:
		sim.selected_army = 0
	_return_btn = Button.new()
	_return_btn.text = "На материк (Enter)"
	_return_btn.visible = true
	_return_btn.add_theme_font_size_override("font_size", 12)
	_return_btn.pressed.connect(_start_exit)
	_return_btn.anchor_left = 0.5
	_return_btn.anchor_top = 1.0
	_return_btn.anchor_right = 0.5
	_return_btn.anchor_bottom = 1.0
	_return_btn.offset_left = -120.0
	_return_btn.offset_top = -56.0
	_return_btn.offset_right = 120.0
	_return_btn.offset_bottom = -16.0
	$HUD.add_child(_return_btn)
	_build_fade_layer()
	if Game.pending_fade == "black":
		_fade.color = Color(0, 0, 0, 1)
		_fade_in = FADE_IN_TIME
	Game.pending_fade = ""
	if "--demo-exit" in OS.get_cmdline_user_args():
		get_tree().create_timer(2.0).timeout.connect(_start_exit)
	_refresh_hud()


# Полноэкранный слой затухания поверх HUD: вход из чёрного / вылет в белые облака.
func _build_fade_layer() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 60
	add_child(layer)
	_fade = ColorRect.new()
	_fade.color = Color(0, 0, 0, 0)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade)


# Выход в надмирье: камера быстро улетает вверх, экран уходит в белые облака.
func _start_exit() -> void:
	if _exit_t >= 0.0:
		return
	_exit_t = 0.0
	_exit_d0 = $CameraRig.dist()


# Каждый кадр: экономика 5 Гц, эффекты смертей, синхронизация рендера с интерполяцией тика.
func _process(_delta: float) -> void:
	if battle == null:
		return
	if _fade_in >= 0.0:
		_fade_in -= _delta
		_fade.color = Color(0, 0, 0, clampf(_fade_in / FADE_IN_TIME, 0.0, 1.0))
		if _fade_in <= 0.0:
			_fade_in = -1.0
			_fade.color = Color(0, 0, 0, 0)
	if _exit_t >= 0.0:
		_exit_t += _delta
		var t := clampf(_exit_t / EXIT_TIME, 0.0, 1.0)
		$CameraRig.set_dist(lerpf(_exit_d0, 500.0, t * t))
		_fade.color = Color(1, 1, 1, clampf((_exit_t - EXIT_TIME * 0.5) / (EXIT_TIME * 0.5), 0.0, 1.0))
		if _exit_t >= EXIT_TIME:
			Game.pending_fade = "white"
			Game.to_overworld()
		return
	_econ_refresh -= _delta
	if _econ_refresh <= 0.0:
		_econ_refresh = 0.2
		_refresh_econ()
	_consume_deaths()
	_update_ghost_and_shots()
	renderer.lod = $CameraRig.lod
	renderer.stage = $CameraRig.stage
	renderer.force_detail = Game.stress_models > 0 and not Game.stress_lod
	renderer.full_count = Game.stress_models > 0
	# Агрегация сима следует стадии зума; база «без LOD» — полный сим.
	var want_stage: int = 0 if renderer.force_detail else $CameraRig.stage
	var want_step: int = 1 if renderer.force_detail else Game.repr_step
	# Потолок представителей в кадре на ближнем зуме: шаг растёт сам,
	# если N/step больше MAX_NEAR_REPR (голый сим тестов не тронут).
	if not renderer.force_detail and want_stage == 0:
		want_step = maxi(want_step, ceili(sim.count() / float(Lod.MAX_NEAR_REPR)))
	if want_stage != _sim_stage or want_step != _sim_step:
		_sim_stage = want_stage
		_sim_step = want_step
		sim.set_stage(want_stage, want_step)
	renderer.sync(Game.tick_alpha)
	_sync_volleys()
	if sim.selected_army >= 0:
		var a := sim.armies[sim.selected_army]
		marker.visible = true
		marker.position = Vector3(a.anchor.x, renderer._ground(a.anchor) + 0.06, a.anchor.y)
		var cmesh := marker.mesh as CylinderMesh
		cmesh.top_radius = a.extent()
		cmesh.bottom_radius = a.extent()
	else:
		marker.visible = false
	for v in _struct_vis:
		var st: SimStructure = v["st"]
		var node: MeshInstance3D = v["node"]
		var mat := node.mesh.material as StandardMaterial3D
		mat.albedo_color = Color(0.6, 0.2, 0.15) if st.team == 1 else Color(0.66, 0.66, 0.72)
	if battle.phase != Battle.Phase.RUNNING:
		center_msg.visible = true
		center_msg.text = "ЗАМОК ПАЛ — клетка захвачена" if battle.phase == Battle.Phase.ATTACKER_WON else "АТАКА ОТБИТА"
		center_msg.add_theme_color_override("font_color", UiTheme.MAGENTA if battle.phase == Battle.Phase.ATTACKER_WON else UiTheme.GREEN)
		_return_btn.visible = true
	_refresh_hud()


# Эффекты смертей из кольцевого пула частиц — без создания узлов на каждую смерть.
func _consume_deaths() -> void:
	for k in sim.death_pos.size():
		var t := sim.death_team[k]
		var pool: Array = _pools[t]
		var p: GPUParticles3D = pool[_pool_idx[t] % pool.size()]
		_pool_idx[t] += 1
		p.global_position = Vector3(sim.death_pos[k].x, 0.6, sim.death_pos[k].y)
		p.restart()
	sim.death_pos.clear()
	sim.death_team.clear()


# Визуал залповых снарядов: позиция по дуге между from и to, размер от splash.
func _sync_volleys() -> void:
	var vs := sim.volleys
	var mm := _volley_mm.multimesh
	mm.instance_count = vs.size()
	for i in vs.size():
		var v: Dictionary = vs[i]
		var u := clampf(float(v["t"]) / maxf(0.01, float(v["dur"])), 0.0, 1.0)
		var from: Vector2 = v["from"]
		var to: Vector2 = v["to"]
		var p := from.lerp(to, u)
		var h := sin(u * PI) * from.distance_to(to) * 0.15
		var wp := Vector3(p.x, renderer._ground(p) + 0.6 + h, p.y)
		var sc := clampf(float(v["splash"]) * 0.2, 0.5, 3.0)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * sc), wp))
		mm.set_instance_color(i, sim.team_colors[int(v["team"])])


# Одноразовый взрыв частиц (смерть юнита); цвет зависит от команды.
func _make_pool(t: int) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.amount = 10
	p.lifetime = 0.5
	p.one_shot = true
	p.explosiveness = 1.0
	p.emitting = false
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 60.0
	pm.initial_velocity_min = 2.0
	pm.initial_velocity_max = 5.0
	pm.gravity = Vector3(0, -9, 0)
	pm.scale_min = 0.6
	pm.scale_max = 1.2
	p.process_material = pm
	var box := BoxMesh.new()
	box.size = Vector3(0.18, 0.18, 0.18)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.7, 0.1, 0.08) if t == 1 else Color(0.2, 0.4, 0.9)
	box.material = mat
	p.draw_pass_1 = box
	add_child(p)
	return p


# Модели структур из симуляции (замок/аванпосты) и кубы ресурсов из данных клетки.
func _build_structure_visuals() -> void:
	var has_fort := false
	for st in sim.structures:
		if st.kind == 1:
			has_fort = true
			$Castle.position = Vector3(st.pos.x, renderer._ground(st.pos), st.pos.y)
			continue
		var node := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(5, 6, 5)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.545, 0.545, 0.518)
		mat.roughness = 1.0
		box.material = mat
		node.mesh = box
		node.position = Vector3(st.pos.x, renderer._ground(st.pos) + 3.0, st.pos.y)
		add_child(node)
		_struct_vis.append({"node": node, "st": st})
	$Castle.visible = has_fort
	var cc := Game.core.cells[battle.cell_id]
	for i in cc.resource_pos.size():
		var rn := MeshInstance3D.new()
		var rb := BoxMesh.new()
		rb.size = Vector3(1.6, 1.6, 1.6)
		var rm := StandardMaterial3D.new()
		rm.albedo_color = _res_color(cc.resource_types[i])
		rm.roughness = 0.6
		rb.material = rm
		rn.mesh = rb
		rn.position = Vector3(cc.resource_pos[i].x, renderer._ground(cc.resource_pos[i]) + 0.8, cc.resource_pos[i].y)
		rn.rotation_degrees = Vector3(0, 45, 0)
		add_child(rn)


# Панель экономики: структуры/постройки, найм, башни, ремонт и отступление.
func _build_econ_ui() -> void:
	_econ_panel = PanelContainer.new()
	_econ_panel.anchor_left = 0.0
	_econ_panel.anchor_top = 1.0
	_econ_panel.anchor_right = 0.0
	_econ_panel.anchor_bottom = 1.0
	_econ_panel.offset_left = 16.0
	_econ_panel.offset_top = -470.0
	_econ_panel.offset_right = 470.0
	_econ_panel.offset_bottom = -16.0
	_econ_panel.add_theme_stylebox_override("panel", UiTheme._box(UiTheme.PANEL, UiTheme.CYAN))
	$HUD.add_child(_econ_panel)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	_econ_panel.add_child(sc)
	var panel := VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(panel)
	_struct_lbl = Label.new()
	_struct_lbl.add_theme_font_size_override("font_size", 12)
	panel.add_child(_struct_lbl)
	var nav := HBoxContainer.new()
	panel.add_child(nav)
	for d in [-1, 1]:
		var nb := Button.new()
		nb.text = "< структура" if d < 0 else "структура >"
		nb.add_theme_font_size_override("font_size", 10)
		nb.pressed.connect(_on_struct_nav.bind(d))
		nav.add_child(nb)
	_bld_box = VBoxContainer.new()
	panel.add_child(_bld_box)
	_build_row = GridContainer.new()
	_build_row.columns = 3
	panel.add_child(_build_row)
	Balance.ensure_loaded()
	var pi := 0
	if Game.core != null:
		for fi in Game.core.factions.size():
			if Game.core.factions[fi].is_player:
				pi = fi
	for def in Balance.building_defs:
		if def.race_limit >= 0 and def.race_limit != pi:
			continue
		_build_ids.append(def.id)
		var b := Button.new()
		b.text = def.display_name
		b.add_theme_font_size_override("font_size", 10)
		b.pressed.connect(_on_build.bind(def.id))
		_build_row.add_child(b)
	_upgrade_btn = Button.new()
	_upgrade_btn.text = "Улучшить выбранное"
	_upgrade_btn.add_theme_font_size_override("font_size", 10)
	_upgrade_btn.pressed.connect(_on_upgrade)
	panel.add_child(_upgrade_btn)
	_repair_btn = Button.new()
	_repair_btn.text = "Восстановить (80 XP+20 мат.)"
	_repair_btn.add_theme_font_size_override("font_size", 10)
	_repair_btn.pressed.connect(_on_repair)
	panel.add_child(_repair_btn)
	_repair_hp_btn = Button.new()
	_repair_hp_btn.text = "Починить структуру (40 XP)"
	_repair_hp_btn.add_theme_font_size_override("font_size", 10)
	_repair_hp_btn.pressed.connect(_on_repair_hp)
	panel.add_child(_repair_hp_btn)
	_retreat_btn = Button.new()
	_retreat_btn.text = "Отступить (сохранить войска)"
	_retreat_btn.add_theme_font_size_override("font_size", 10)
	_retreat_btn.pressed.connect(_on_retreat)
	panel.add_child(_retreat_btn)
	_hire_row = GridContainer.new()
	(_hire_row as GridContainer).columns = 3
	panel.add_child(_hire_row)
	_hire_ids = HIRE_TYPES.duplicate()
	var pr: String = Balance.race_of_faction(pi)
	if pr != "":
		for role in Balance.roster[pr]["units"]:
			_hire_ids.append(Balance.roster[pr]["units"][role])
	for tid in _hire_ids:
		var hb := Button.new()
		hb.text = "+5 %s" % StrategyCore.unit_def(tid).display_name
		hb.add_theme_font_size_override("font_size", 10)
		hb.pressed.connect(_on_hire.bind(tid))
		_hire_row.add_child(hb)
	var trow := HBoxContainer.new()
	panel.add_child(trow)
	for d in StrategyCore.TOWER_DEFS:
		var tb := Button.new()
		tb.text = "%s (%d XP)" % [d.display_name, d.cost_gold]
		tb.add_theme_font_size_override("font_size", 10)
		tb.pressed.connect(_on_place.bind(d.id))
		trow.add_child(tb)
	_tower_lbl = Label.new()
	_tower_lbl.add_theme_font_size_override("font_size", 10)
	panel.add_child(_tower_lbl)
	var tbtns := HBoxContainer.new()
	panel.add_child(tbtns)
	_tower_sell = Button.new()
	_tower_sell.text = "Продать (полцены)"
	_tower_sell.add_theme_font_size_override("font_size", 10)
	_tower_sell.pressed.connect(_on_sell)
	tbtns.add_child(_tower_sell)
	_tower_up = Button.new()
	_tower_up.text = "Улучшить башню"
	_tower_up.add_theme_font_size_override("font_size", 10)
	_tower_up.pressed.connect(_on_tower_up)
	tbtns.add_child(_tower_up)
	_tower_prio = Button.new()
	_tower_prio.text = "Приоритет цели"
	_tower_prio.add_theme_font_size_override("font_size", 10)
	_tower_prio.pressed.connect(_on_prio)
	tbtns.add_child(_tower_prio)
	_queue_lbl = Label.new()
	_queue_lbl.add_theme_font_size_override("font_size", 10)
	panel.add_child(_queue_lbl)


# Визуал башен: призрак размещения с кольцом радиуса и пул снарядов (12 шт.).
func _build_tower_visuals() -> void:
	_ghost = MeshInstance3D.new()
	var gb := BoxMesh.new()
	gb.size = Vector3(2, 4, 2)
	var gm := StandardMaterial3D.new()
	gm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gm.albedo_color = Color(0.2, 0.9, 0.4, 0.5)
	gb.material = gm
	_ghost.mesh = gb
	_ghost.visible = false
	add_child(_ghost)
	_ghost_ring = MeshInstance3D.new()
	var rc := CylinderMesh.new()
	rc.height = 0.05
	rc.radial_segments = 48
	var rm := StandardMaterial3D.new()
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.albedo_color = Color(0.2, 0.9, 0.4, 0.15)
	rc.material = rm
	_ghost_ring.mesh = rc
	_ghost_ring.visible = false
	add_child(_ghost_ring)
	for k in 12:
		var sn := MeshInstance3D.new()
		var sb := SphereMesh.new()
		sb.radius = 0.25
		sb.height = 0.5
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(1, 0.8, 0.3)
		sm.emission_enabled = true
		sm.emission = Color(1, 0.6, 0.2)
		sb.material = sm
		sn.mesh = sb
		sn.visible = false
		add_child(sn)
		_shot_pool.append(sn)


# Проверка места башни: проходимость, границы арены, зазоры до структур и других башен.
func _tower_valid(p: Vector2) -> bool:
	if map.blocked(p) or absf(p.x) > GameMap.HALF - 5.0 or absf(p.y) > GameMap.HALF - 5.0:
		return false
	for st in sim.structures:
		if p.distance_to(st.pos) < st.radius + 2.0:
			return false
	for tw in sim.towers:
		if p.distance_to(tw.pos) < 3.0:
			return false
	return true


func _tower_at(p: Vector2) -> int:
	for i in sim.towers.size():
		if p.distance_to(sim.towers[i].pos) < 2.5:
			return i
	return -1


func _on_place(id: String) -> void:
	_placing = id
	_tower_sel = -1


func _on_sell() -> void:
	Game.core.sell_tower(_econ_cell(), _tower_sel)
	_tower_sel = -1
	_refresh_econ()


func _on_tower_up() -> void:
	Game.core.upgrade_tower(_econ_cell(), _tower_sel)
	_refresh_econ()


func _on_prio() -> void:
	Game.core.cycle_tower_priority(_econ_cell(), _tower_sel)
	_refresh_econ()


func _econ_cell() -> Cell:
	return Game.core.cells[battle.cell_id]


# Синхронизация узлов башен с sim; призрак под курсором; снаряды летят за 0.15 с (lerp по t).
func _update_ghost_and_shots() -> void:
	while _tower_nodes.size() < sim.towers.size():
		var tn := MeshInstance3D.new()
		var tb := BoxMesh.new()
		tb.size = Vector3(2, 4, 2)
		var tm := StandardMaterial3D.new()
		tm.albedo_color = Color(0.6, 0.6, 0.66)
		tm.roughness = 0.9
		tb.material = tm
		tn.mesh = tb
		add_child(tn)
		_tower_nodes.append(tn)
	while _tower_nodes.size() > sim.towers.size():
		var rn: MeshInstance3D = _tower_nodes.pop_back()
		rn.queue_free()
	for i in sim.towers.size():
		_tower_nodes[i].position = Vector3(sim.towers[i].pos.x, 2.0, sim.towers[i].pos.y)
	if _placing != "":
		var gp3: Variant = _ground_point(get_viewport().get_mouse_position())
		if gp3 != null:
			var d := StrategyCore.tower_def(_placing)
			_ghost.visible = true
			_ghost_ring.visible = true
			_ghost.position = Vector3(gp3.x, 2.0, gp3.y)
			_ghost_ring.position = Vector3(gp3.x, renderer._ground(gp3) + 0.06, gp3.y)
			var rc := _ghost_ring.mesh as CylinderMesh
			rc.top_radius = d.attack_range
			rc.bottom_radius = d.attack_range
			var ok := _tower_valid(gp3)
			(_ghost.mesh.material as StandardMaterial3D).albedo_color = Color(0.2, 0.9, 0.4, 0.5) if ok else Color(0.9, 0.2, 0.2, 0.5)
		else:
			_ghost.visible = false
			_ghost_ring.visible = false
	else:
		_ghost.visible = false
		_ghost_ring.visible = false
	for k in _shot_pool.size():
		var node := _shot_pool[k]
		if k < sim.shots.size():
			var s: Dictionary = sim.shots[k]
			var pr := clampf(1.0 - float(s["t"]) / 0.15, 0.0, 1.0)
			var a: Vector2 = s["from"]
			var b2: Vector2 = s["to"]
			var p2 := a.lerp(b2, pr)
			node.visible = true
			node.position = Vector3(p2.x, 1.2, p2.y)
		else:
			node.visible = false


# Обновление панели экономики: доступность кнопок по золоту/руде/слотам; только своя оборона.
func _refresh_econ() -> void:
	if battle == null or not Game.control_enabled:
		_econ_panel.visible = false
		return
	_econ_panel.visible = true
	var c := _econ_cell()
	if c.structures.is_empty():
		return
	_struct_sel = clampi(_struct_sel, 0, c.structures.size() - 1)
	var st := c.structures[_struct_sel]
	var f := Game.core.factions[c.owner]
	var ore: float = f.ores.get(f.res_focus, 0.0)
	_struct_lbl.text = "%s · %d/%d HP · слоты %d/%d%s" % ["Крепость" if st.kind == CellStructure.Kind.FORTRESS else "Аванпост", int(st.hp), int(st.max_hp), st.buildings.size(), st.slots(), " · РУИНЫ" if st.ruined else ""]
	for ch in _bld_box.get_children():
		ch.free()
	_bld_sel = clampi(_bld_sel, -1, st.buildings.size() - 1)
	for i in st.buildings.size():
		var b := st.buildings[i]
		var bb := Button.new()
		bb.toggle_mode = true
		bb.add_theme_font_size_override("font_size", 10)
		bb.text = "%s Lv%d · %s" % [b.def.display_name, b.level, "готово" if b.ready() else "строится %.0fс" % b.build_left]
		bb.set_pressed_no_signal(i == _bld_sel)
		bb.pressed.connect(_on_bld_sel.bind(i))
		_bld_box.add_child(bb)
	for i in _build_row.get_child_count():
		var def: BuildingDef = StrategyCore.build_def(_build_ids[i])
		var btn := _build_row.get_child(i) as Button
		btn.disabled = st.ruined or st.buildings.size() >= st.slots() or st.find_building(def.id) != null or f.gold < def.cost_gold or ore < def.cost_ore
	var ub: Building = st.buildings[_bld_sel] if _bld_sel >= 0 else null
	_upgrade_btn.disabled = ub == null or not ub.ready() or ub.level >= ub.def.max_level or f.gold < ub.def.cost_gold * ub.level or ore < ub.def.cost_ore * ub.level
	_repair_btn.visible = st.ruined
	_repair_btn.disabled = f.gold < 80 or ore < 20
	for i in _hire_row.get_child_count():
		var tid: String = _hire_ids[i]
		var hb := _hire_row.get_child(i) as Button
		var has := false
		var ud := StrategyCore.unit_def(tid)
		for s2 in c.structures:
			if s2.ruined:
				continue
			for b2 in s2.buildings:
				if b2.ready() and (b2.def.hire_type == tid or (ud != null and ud.race != "" and b2.def.id == ud.race + "_production")):
					has = true
		hb.disabled = not has or f.gold < StrategyCore.unit_def(tid).cost_gold * 5
	_queue_lbl.text = "Очередь найма: %d · гарнизон %d/%d" % [c.hire_queue.size(), c.garrison_total(), c.garrison_cap()]
	if _tower_sel >= c.towers.size():
		_tower_sel = -1
	if _tower_sel >= 0:
		var tw := c.towers[_tower_sel]
		_tower_lbl.text = "Башня: %s Lv%d · приоритет: %s" % [tw.def.display_name, tw.level, ["ближайший", "сильный", "слабый"][tw.priority]]
		_tower_up.disabled = tw.level >= tw.def.max_level or f.gold < tw.def.cost_gold * tw.level
	else:
		_tower_lbl.text = "Башен: %d · клик по башне — выбор, ПКМ/Esc — отмена размещения" % c.towers.size()
		_tower_up.disabled = true
	_tower_sell.disabled = _tower_sel < 0
	_tower_prio.disabled = _tower_sel < 0
	_repair_hp_btn.disabled = f.gold < 40 or st.hp >= st.max_hp
	_retreat_btn.visible = battle != null and not battle.peace and Game.control_enabled and battle.defender == Game.core.player_id()


func _on_struct_nav(d: int) -> void:
	var c := _econ_cell()
	_struct_sel = wrapi(_struct_sel + d, 0, maxi(1, c.structures.size()))
	_bld_sel = -1
	_refresh_econ()


func _on_bld_sel(i: int) -> void:
	_bld_sel = i
	_refresh_econ()


func _on_build(id: String) -> void:
	Game.core.build(_econ_cell(), _struct_sel, id)
	_refresh_econ()


func _on_upgrade() -> void:
	var st := _econ_cell().structures[_struct_sel]
	if _bld_sel >= 0 and _bld_sel < st.buildings.size():
		Game.core.upgrade(_econ_cell(), _struct_sel, st.buildings[_bld_sel].def.id)
	_refresh_econ()


func _on_repair() -> void:
	Game.core.repair(_econ_cell(), _struct_sel)
	_refresh_econ()


func _on_repair_hp() -> void:
	Game.core.repair_hp(_econ_cell(), _struct_sel)
	_refresh_econ()


func _on_retreat() -> void:
	Game.core.retreat(_econ_cell())


func _on_hire(tid: String) -> void:
	Game.core.hire(_econ_cell(), tid, 5)
	_refresh_econ()


func _res_color(t: String) -> Color:
	match t:
		"сплавы":
			return Color(0.55, 0.6, 0.7)
		"композиты":
			return Color(0.5, 0.4, 0.3)
		"хитин":
			return Color(0.85, 0.85, 0.8)
		"обсидиан":
			return Color(0.5, 0.3, 0.55)
		_:
			return Color(0.6, 0.6, 0.6)


func _build_command_ui() -> void:
	var ui := VBoxContainer.new()
	ui.anchor_left = 1.0
	ui.anchor_top = 1.0
	ui.anchor_right = 1.0
	ui.anchor_bottom = 1.0
	ui.offset_left = -560.0
	ui.offset_top = -80.0
	ui.offset_right = -16.0
	ui.offset_bottom = -16.0
	$HUD.add_child(ui)
	var templates_row := HBoxContainer.new()
	ui.add_child(templates_row)
	for idx in 5:
		var b := Button.new()
		b.text = Formation.NAMES[idx]
		b.toggle_mode = true
		b.add_theme_font_size_override("font_size", 12)
		b.pressed.connect(_on_template.bind(idx))
		templates_row.add_child(b)
		_template_btns.append(b)
	var actions := HBoxContainer.new()
	ui.add_child(actions)
	_split_btn = Button.new()
	_split_btn.text = "Разделить (X)"
	_split_btn.add_theme_font_size_override("font_size", 12)
	_split_btn.pressed.connect(_split_army)
	actions.add_child(_split_btn)


# Переиспользует опустевшее войско, иначе создаёт новое — чтобы не плодить пустые армии.
func _make_army(anchor: Vector2) -> Army:
	for a in sim.armies:
		if a.unit_count == 0:
			a.anchor = anchor
			a.facing = 0.0
			a.set_template(Formation.Template.LINE)
			return a
	var a := Army.new()
	a.anchor = anchor
	a.color = PALETTE[sim.armies.size() % PALETTE.size()]
	sim.add_army(a)
	return a


# Разделение выбранного войска пополам в свободную точку рядом; поля пересчитываются.
func _split_army() -> void:
	var sel := sim.selected_army
	if sel < 0:
		return
	var a := sim.armies[sel]
	if a.unit_count < 2:
		return
	var b := _make_army(map.free_pos(a.anchor + Vector2(a.extent() + 4.0, 0.0)))
	b.unit_type = a.unit_type
	sim.move_units(sel, b.id, a.unit_count / 2)
	sim.invalidate_army_field(sel)
	sim.invalidate_army_field(b.id)


func _on_template(idx: int) -> void:
	if sim.selected_army >= 0:
		sim.armies[sim.selected_army].set_template(idx)


# Ввод: ЛКМ — выбор/размещение (клик vs перетаскивание), ПКМ — приказ идти,
# 1-5 — шаблоны строя, R — поворот, X — разделение, Esc — сброс; Enter — выход после боя.
func _unhandled_input(event: InputEvent) -> void:
	if _exit_t >= 0.0:
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_ENTER:
		if battle != null and (battle.peace or battle.phase != Battle.Phase.RUNNING):
			_start_exit()
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_lmb_down = true
			_lmb_pos = event.position
			_lmb_moved = false
		else:
			if _lmb_down and not _lmb_moved and Game.control_enabled:
				var gp2: Variant = _ground_point(event.position)
				if gp2 != null:
					if _placing != "":
						if _tower_valid(gp2):
							Game.core.place_tower(_econ_cell(), _placing, gp2)
							_placing = ""
					else:
						var ti := _tower_at(gp2)
						if ti >= 0:
							_tower_sel = ti
						else:
							_select_at(gp2, event.shift_pressed)
			_lmb_down = false
		return
	if event is InputEventMouseMotion and _lmb_down:
		if event.position.distance_to(_lmb_pos) > 6.0:
			_lmb_moved = true
		if _lmb_moved:
			$CameraRig.pan_pixels(event.relative)
		return
	if not Game.control_enabled:
		return
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT and _placing != "":
			_placing = ""
			return
		var gp: Variant = _ground_point(event.position)
		if gp == null:
			return
		if event.button_index == MOUSE_BUTTON_RIGHT and sim.selected_army >= 0:
			sim.armies[sim.selected_army].anchor = gp
			sim.invalidate_army_field(sim.selected_army)
	elif event is InputEventKey and event.pressed:
		var sel := sim.selected_army
		match event.keycode:
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:
				if sel >= 0:
					sim.armies[sel].set_template(event.keycode - KEY_1)
			KEY_R:
				if sel >= 0:
					sim.armies[sel].facing += deg_to_rad(15.0)
			KEY_X:
				_split_army()
			KEY_ESCAPE:
				sim.selected_army = -1
				_placing = ""
				_tower_sel = -1


# Выбор ближайшего войска в радиусе охвата; Shift+клик — слияние с уже выбранным.
func _select_at(gp: Vector2, shift: bool) -> void:
	var best := -1
	var best_d := INF
	for a in sim.armies:
		if a.unit_count == 0:
			continue
		var d := a.anchor.distance_to(gp)
		if d < a.extent() + 2.0 and d < best_d:
			best = a.id
			best_d = d
	if shift and sim.selected_army >= 0 and best >= 0 and best != sim.selected_army:
		sim.merge(best, sim.selected_army)
		return
	sim.selected_army = best


# Экранный луч -> точка на плоскости земли y=0 (null, если луч параллелен/смотрит вверх).
func _ground_point(screen: Vector2) -> Variant:
	var origin := cam.project_ray_origin(screen)
	var dir := cam.project_ray_normal(screen)
	if absf(dir.y) < 0.0001:
		return null
	var t := -origin.y / dir.y
	if t < 0.0:
		return null
	var p := origin + dir * t
	return Vector2(p.x, p.z)


# Визуал карты: меш рельефа из GameMap и деревья/камни через MultiMesh.
func _apply_map_visuals() -> void:
	$Ground.mesh = map.build_terrain_mesh()
	var gmat := StandardMaterial3D.new()
	gmat.vertex_color_use_as_albedo = true
	gmat.roughness = 1.0
	$Ground.material_override = gmat
	_prop_nodes_clear()
	_prop_nodes.append(_make_prop_mm(map.tree_xforms, LowPoly.conifer(), 0.0))
	_prop_nodes.append(_make_prop_mm(map.rock_xforms, LowPoly.rock(), 0.0))
	# Готовая карта: объекты окружения env_* группами по ключу меша (один MultiMesh на группу).
	for key in map.prop_groups:
		var pmesh := LowPoly.env_glb(0, map.prop_race, key)
		_prop_nodes.append(_make_prop_mm(map.prop_groups[key], pmesh, 0.0))
	if _fog_skirt == null:
		_build_fog_skirt()


var _fog_skirt: Node3D


func _fog_quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, ai: float, ao: float) -> void:
	var gray := Color(0.35, 0.36, 0.38)
	var ci := Color(gray.r, gray.g, gray.b, ai)
	var co := Color(gray.r, gray.g, gray.b, ao)
	st.set_color(ci)
	st.add_vertex(a)
	st.set_color(ci)
	st.add_vertex(b)
	st.set_color(co)
	st.add_vertex(c)
	st.set_color(ci)
	st.add_vertex(a)
	st.set_color(co)
	st.add_vertex(c)
	st.set_color(co)
	st.add_vertex(d)


# Серая «юбка» тумана по краям арены: скрывает обрез карты и растворяет горизонт.
func _build_fog_skirt() -> void:
	var root := Node3D.new()
	var base := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1200, 1200)
	var bm := StandardMaterial3D.new()
	bm.albedo_color = Color(0.35, 0.36, 0.38)
	bm.roughness = 1.0
	pm.material = bm
	base.mesh = pm
	base.position = Vector3(0, -0.5, 0)
	root.add_child(base)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h0 := GameMap.HALF
	var h1 := GameMap.HALF + 50.0
	var y := 0.05
	_fog_quad(st, Vector3(h0, y, -h0), Vector3(h0, y, h0), Vector3(h1, y, h1), Vector3(h1, y, -h1), 0.0, 1.0)
	_fog_quad(st, Vector3(-h0, y, h0), Vector3(-h0, y, -h0), Vector3(-h1, y, -h1), Vector3(-h1, y, h1), 0.0, 1.0)
	_fog_quad(st, Vector3(-h0, y, h0), Vector3(h0, y, h0), Vector3(h1, y, h1), Vector3(-h1, y, h1), 0.0, 1.0)
	_fog_quad(st, Vector3(h0, y, -h0), Vector3(-h0, y, -h0), Vector3(-h1, y, -h1), Vector3(h1, y, -h1), 0.0, 1.0)
	var ring := MeshInstance3D.new()
	ring.mesh = st.commit()
	var rm := StandardMaterial3D.new()
	rm.vertex_color_use_as_albedo = true
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.roughness = 1.0
	rm.cull_mode = BaseMaterial3D.CULL_DISABLED
	ring.material_override = rm
	root.add_child(ring)
	add_child(root)
	_fog_skirt = root


var _prop_nodes: Array[Node] = []
var _struct_vis: Array = []
var _econ_panel: PanelContainer
var _struct_lbl: Label
var _bld_box: VBoxContainer
var _build_row: GridContainer
var _upgrade_btn: Button
var _repair_btn: Button
var _hire_row: Container
var _queue_lbl: Label
var _struct_sel: int = 0
var _bld_sel: int = -1
var _econ_refresh: float = 0.0
var _lmb_down := false
var _lmb_pos := Vector2.ZERO
var _lmb_moved := false
var _placing: String = ""
var _ghost: MeshInstance3D
var _ghost_ring: MeshInstance3D
var _tower_sel: int = -1
var _tower_lbl: Label
var _tower_sell: Button
var _tower_up: Button
var _tower_prio: Button
var _repair_hp_btn: Button
var _retreat_btn: Button
var _shot_pool: Array[MeshInstance3D] = []
var _tower_nodes: Array[MeshInstance3D] = []


func _prop_nodes_clear() -> void:
	for n in _prop_nodes:
		n.queue_free()
	_prop_nodes.clear()


# Декорации (деревья/камни) одним MultiMesh — тысячи объектов за один вызов отрисовки.
func _make_prop_mm(xforms: Array[Transform3D], mesh: Mesh, y_factor: float) -> MultiMeshInstance3D:
	var node := MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	mm.mesh = mesh
	node.material_override = mat
	mm.instance_count = xforms.size()
	for i in xforms.size():
		var t := xforms[i]
		var s := t.basis.x.length()
		mm.set_instance_transform(i, Transform3D(t.basis, t.origin + Vector3(0, y_factor * s, 0)))
	node.multimesh = mm
	add_child(node)
	return node


# HUD боя: сводка структур/гарнизонов/резерва, статус волны и подсказки по выбранному войску.
func _refresh_hud() -> void:
	if battle == null:
		return
	var att := Game.core.factions[battle.attacker].country
	var def := "нейтралы" if battle.defender < 0 else Game.core.factions[battle.defender].country
	if sim.structures.is_empty():
		stats_label.text = "Замок: %d HP   Гарнизон: %d   Атакующие: %d   Резерв: %d" % [maxi(0, ceili(sim.castle_hp)), sim.team_counts[0], sim.team_counts[1], battle.reserve_total()]
	else:
		var hp_left := 0.0
		for st in sim.structures:
			if st.team == 0:
				hp_left += st.hp
		stats_label.text = "Структуры: %d/%d   HP целей: %d   Гарнизон: %d   Атакующие: %d   Резерв: %d" % [battle.struct_taken, battle.struct_total, maxi(0, ceili(hp_left)), sim.team_counts[0], sim.team_counts[1], battle.reserve_total()]
	if battle.peace:
		var cc := Game.core.cells[battle.cell_id]
		wave_label.text = "Осмотр гекса (%d,%d) · %s · %04.1f с · %s" % [cc.coord.x, cc.coord.y, def, battle.duration, "ваша территория" if Game.control_enabled else "чужая территория"]
	else:
		wave_label.text = "%s атакует %s · %04.1f с · %s" % [att, def, battle.duration, "ваша оборона" if Game.control_enabled else "наблюдение"]
	wave_label.add_theme_color_override("font_color", UiTheme.STEEL if battle.peace else UiTheme.MAGENTA)
	var sel := sim.selected_army
	if sel >= 0:
		var a := sim.armies[sel]
		army_label.text = "Войско #%d: %d воинов · %s · ПКМ — идти, 1-5 — шаблон, R — поворот, X — разделить, Shift+ЛКМ — совместить" % [sel + 1, a.unit_count, Formation.NAMES[a.template]]
	else:
		army_label.text = "ЛКМ — выбрать войско · ПКМ — приказ идти · Esc — снять выбор" if Game.control_enabled else "Наблюдение: приказы недоступны"
	_split_btn.disabled = sel < 0 or sim.armies[sel].unit_count < 2
	for idx in 5:
		_template_btns[idx].disabled = sel < 0 or not Game.control_enabled
		_template_btns[idx].set_pressed_no_signal(sel >= 0 and sim.armies[sel].template == idx)
