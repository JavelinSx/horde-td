class_name HordeRenderer
extends MultiMeshInstance3D

var sim: UnitSim
var map: GameMap
# LOD клетки из CameraRig (выставляет main): 1 = вид сверху (гиганты войск).
var lod: int = 0
# Стадия состава войск из CameraRig (выставляет main): 0 — представители,
# 1 — группы 10:1/30:1, 2 — один гигант на войско. Активных представителей
# и их масштабы считает сим (UnitSim.set_stage), рендер только рисует.
var stage: int = 1
# Stress-замер (--stress-models): все юниты полной моделью, без LOD и без
# репрезентативного sampling — рисуются ровно N инстансов.
var force_detail: bool = false
# Stress с работающим LOD (--stress-lod): sampling выключен, LOD включён.
var full_count: bool = false
var _bld: MultiMeshInstance3D
# MultiMesh на (ступень, тип юнита): меш по расе типа и ступени LOD-цепочки.
var _mm_nodes: Dictionary = {}
# Процедурная анимация без скелета: свои часы (сим в стрессе заморожен).
var _anim_t := 0.0
var _last_delta := 0.016
# Сглаженный признак движения по инстансам: без него поза щёлкает на пороге
# скорости 0.05 (в толпе скорость постоянно пересекает порог) — видимое дёрганье.
var _move_blend := PackedFloat32Array()
var _race_override := ""
var _all_lod0 := false
# Гиганты стадии 2 со скелетными клипами (по одному инстансу на группу войска).
var _giants: Dictionary = {}
# Ниже этого экранного размера представитель стадии 0 не рисуется: нечитаемая
# точка, а сим при этом продолжает считать его группу.
const MIN_DRAW_PX := 6.0
# Инстансы по стадиям (0/1/2): представители / группы / гиганты войск.
# Читает load_monitor для отчёта.
var bucket_counts: Array[int] = [0, 0, 0]


func _ready() -> void:
	add_to_group("horde_renderer")
	# Визуальные флаги стресс-замеров: орда мешем другой расы (обычная игра —
	# раса юнита из races.json, базовые юниты — oxygen); --all-lod0 — все
	# ступени мешем LOD0 (агрегация количества остаётся).
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--models-race="):
			_race_override = arg.trim_prefix("--models-race=")
		elif arg == "--all-lod0":
			_all_lod0 = true
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_bld = MultiMeshInstance3D.new()
	_bld.multimesh = _make_mm(LowPoly.cube())
	_bld.material_override = _make_mat()
	add_child(_bld)


# Меш ступени 0/1/2 = LOD0/LOD1/LOD2 расы юнита. Гигант войска (ступень 2)
# крупный на экране — ему полный бюджет 8000, а не билборд: билборды остались
# бы кашей на таком размере. --all-lod0 гасит все ступени в LOD0.
func _node_for(bucket: int, t: int) -> MultiMeshInstance3D:
	var key := "%d_%d" % [bucket, t]
	if _mm_nodes.has(key):
		return _mm_nodes[key]
	var ku := LowPoly.unit_key(UnitSim.defs()[t])
	var race: String = _race_override if _race_override != "" else ku[0]
	var unit: String = ku[1]
	var level := 0 if _all_lod0 else bucket
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = _make_mm(LowPoly.unit_glb(level, race, unit))
	var tex := LowPoly.unit_atlas(race, unit, level)
	mi.material_override = LowPoly.atlas_mat(tex, true, Color.WHITE) if tex != null else _make_mat()
	# Тени юнитов off: теневой проход иначе рендерит всю геометрию повторно.
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_mm_nodes[key] = mi
	return mi


func _race_of(t: int) -> String:
	if _race_override != "":
		return _race_override
	var d = UnitSim.defs()[t]
	return d.race if d.race != "" else "oxygen"


func _process(delta: float) -> void:
	_anim_t += delta
	_last_delta = delta


func _make_mm(mesh: Mesh) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	return mm


func _make_mat() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.roughness = 1.0
	return mat


func sync(alpha: float) -> void:
	if sim == null:
		return
	var n := sim.count()
	var cam := get_viewport().get_camera_3d()
	var cam_pos := cam.global_position if cam != null else Vector3.ZERO
	var focal := get_viewport().get_visible_rect().size.y / (2.0 * tan(deg_to_rad(cam.fov) * 0.5)) if cam != null else 0.0
	var per_type: Array[Dictionary] = [{}, {}, {}]
	var giant_n: Dictionary = {}
	var used_giants: Dictionary = {}
	Balance.ensure_loaded()
	for i in n:
		if not force_detail and sim.active[i] == 0:
			continue
		var p := sim.prev_pos[i].lerp(sim.pos[i], alpha)
		var s := sim.vis_size[i]
		var wp := Vector3(p.x, _ground(p), p.y)
		var c: Color = sim.team_colors[sim.team[i]]
		var ai: int = sim.army_of[i] if sim.team[i] == 0 else -1
		if ai >= 0:
			var a := sim.armies[ai]
			c = a.color
			if a.id == sim.selected_army:
				c = c.lightened(0.3)
		var bucket := 0 if force_detail else stage
		if bucket == 0 and not force_detail:
			var d := cam_pos.distance_to(wp)
			if (1.4 * s) * focal / maxf(d, 0.001) < MIN_DRAW_PX:
				continue
		# Процедурные шаги/покачивания: bob и наклон вперёд при движении,
		# дыхание и лёгкое покачивание в покое; фаза от индекса рассинхронизирует
		# толпу, крупные формы (гиганты) дышат и шагают медленнее.
		var phase := float(i) * 0.6180339887 * TAU
		# Пол по slow: у сжатых числом армии мелких юнитов bob иначе ~3 Гц — дёрганье.
		var slow := sqrt(maxf(s, 0.5))
		if _move_blend.size() < n:
			_move_blend.resize(n)
		# Пропорционально скорости, а не бинарный порог: юнит, который в толпе лишь
		# слегка дрожит от сепарации (vel~0.1), не должен получать полный bob ~3 Гц.
		var mb := lerpf(_move_blend[i], clampf(sim.vel[i].length() / 1.5, 0.0, 1.0),
			clampf(_last_delta * 10.0, 0.0, 1.0))
		_move_blend[i] = mb
		var b := Basis(Vector3.UP, sim.facing[i])
		# sin² вместо |sin|: мягкая производная в точке касания — шаг без удара.
		var step := sin(_anim_t * (9.0 / slow) + phase)
		var bob := mb * step * step * 0.12 * s
		var sy := s * (1.0 + 0.03 * (1.0 - mb) * sin(_anim_t * (1.8 / slow) + phase))
		b = b * Basis(b.x, 0.14 * mb)
		b = b * Basis(b.z, 0.05 * (1.0 - mb) * sin(_anim_t * (0.9 / slow) + phase))
		b = b * Basis(Vector3.UP, 0.05 * (1.0 - mb) * sin(_anim_t * (0.6 / slow) + phase * 1.7))
		var tr := Transform3D(b.scaled(Vector3(s, sy, s)), wp + Vector3(0.0, bob, 0.0))
		var t: int = sim.utype[i]
		if bucket == 2:
			# Гигант — один инстанс: скелетные клипы вместо процедурки.
			var tpl := LowPoly.unit_anim_scene(_race_of(t))
			if tpl != null:
				var gk := "%d_%d" % [t, giant_n.get(t, 0)]
				giant_n[t] = giant_n.get(t, 0) + 1
				var node: Node3D = _giants.get(gk)
				if node == null:
					node = tpl.duplicate()
					add_child(node)
					_giants[gk] = node
				node.visible = true
				node.transform = tr
				var ku := LowPoly.unit_key(UnitSim.defs()[t])
				var gr: String = _race_override if _race_override != "" else ku[0]
				var gtex := LowPoly.unit_atlas(gr, ku[1], 0)
				for mi in node.find_children("*", "MeshInstance3D", true, false):
					if gtex != null:
						var sm := mi.material_override as ShaderMaterial
						if sm == null:
							sm = LowPoly.atlas_mat(gtex, false, c)
							mi.material_override = sm
						sm.set_shader_parameter("team_color", c)
					else:
						var mat := mi.material_override as StandardMaterial3D
						if mat == null:
							mat = _make_mat()
							mi.material_override = mat
						mat.albedo_color = c
				var pl := node.find_child("AnimationPlayer", true, false) as AnimationPlayer
				if pl != null:
					var want := "walk" if sim.vel[i].length() > 0.05 else "idle"
					if pl.current_animation != want:
						pl.play(want)
				used_giants[gk] = true
				continue
		var d: Dictionary = per_type[bucket]
		if not d.has(t):
			var ts: Array[Transform3D] = []
			var cs: Array[Color] = []
			d[t] = [ts, cs]
		var pair: Array = d[t]
		pair[0].append(tr)
		pair[1].append(c)
	var counts: Array[int] = [0, 0, 0]
	for bucket in 3:
		for t in per_type[bucket]:
			var pair: Array = per_type[bucket][t]
			_fill(_node_for(bucket, t).multimesh, pair[0], pair[1])
			counts[bucket] += pair[0].size()
	for key in _mm_nodes:
		var bi := int(key.get_slice("_", 0))
		var ti := int(key.get_slice("_", 1))
		if not per_type[bi].has(ti):
			_mm_nodes[key].multimesh.instance_count = 0
	for gk in _giants:
		if not used_giants.has(gk):
			_giants[gk].visible = false
	counts[2] += used_giants.size()
	bucket_counts = counts
	_sync_buildings()


# Расовые здания структур — кубы вокруг позиции структуры (плейсхолдеры до моделей).
func _sync_buildings() -> void:
	var bt: Array[Transform3D] = []
	var bc: Array[Color] = []
	for st in sim.structures:
		if st.cell_struct == null:
			continue
		var nb := st.cell_struct.buildings.size()
		for bi in nb:
			var ang := TAU * bi / maxi(1, nb)
			var p := st.pos + Vector2(cos(ang), sin(ang)) * (st.radius + 2.0)
			var wp := Vector3(p.x, _ground(p), p.y)
			bt.append(Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 2.2), wp))
			bc.append(sim.team_colors[st.team])
	_fill(_bld.multimesh, bt, bc)


# Высота реальной плоскости фасетки рельефа: меш строится квадами MESH_STRIDE
# клеток с диагональю p00-p11 (build_terrain_mesh). Попер-клеточная выборка давала
# высоту, не совпадающую с видимой фасеткой — юниты дёргались на склонах.
func _ground(p: Vector2) -> float:
	if map == null:
		return 0.0
	var st := GameMap.MESH_STRIDE
	var fx := (p.x + GameMap.HALF) / GameMap.CELL
	var fy := (p.y + GameMap.HALF) / GameMap.CELL
	var cx := clampi(int(floor(fx / st)) * st, 0, GameMap.N - st)
	var cy := clampi(int(floor(fy / st)) * st, 0, GameMap.N - st)
	var u := clampf((fx - cx) / st, 0.0, 1.0)
	var v := clampf((fy - cy) / st, 0.0, 1.0)
	var w := GameMap.N + 1
	var x2 := cx + st
	var y2 := cy + st
	var h00 := map.heights[cy * w + cx]
	var h10 := map.heights[cy * w + x2]
	var h11 := map.heights[y2 * w + x2]
	var h01 := map.heights[y2 * w + cx]
	var h := h00 * (1.0 - u) + h10 * (u - v) + h11 * v if v <= u else h00 * (1.0 - v) + h11 * u + h01 * (v - u)
	return h + 0.05


func _fill(mm: MultiMesh, ts: Array[Transform3D], cs: Array[Color]) -> void:
	mm.instance_count = ts.size()
	for i in ts.size():
		mm.set_instance_transform(i, ts[i])
		mm.set_instance_color(i, cs[i])
