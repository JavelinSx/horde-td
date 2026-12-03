# Фабрика лоу-поли мешей (статические методы): юниты, деревья, камни, сфера планеты.
# Всё строится процедурно через SurfaceTool с вершинными цветами — без внешних ассетов.
# Используют HordeRenderer (юниты), main.gd (декорации) и overworld (сфера).
class_name LowPoly
extends RefCounted


# Треугольник с плоской нормалью на все вершины — фирменный гранёный (faceted) стиль.
static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, col: Color) -> void:
	var n := (b - a).cross(c - a).normalized()
	st.set_color(col)
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(b)
	st.set_normal(n)
	st.add_vertex(c)


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color) -> void:
	_tri(st, a, b, c, col)
	_tri(st, a, c, d, col)


# Коробка из 6 квадов: каждая грань задаётся тройкой осей (нормаль, u, v).
static func _box(st: SurfaceTool, center: Vector3, size: Vector3, col: Color) -> void:
	var h := size * 0.5
	var axes := [
		[Vector3.RIGHT, Vector3.UP, Vector3.BACK],
		[Vector3.LEFT, Vector3.BACK, Vector3.UP],
		[Vector3.UP, Vector3.BACK, Vector3.RIGHT],
		[Vector3.DOWN, Vector3.RIGHT, Vector3.BACK],
		[Vector3.BACK, Vector3.RIGHT, Vector3.UP],
		[Vector3.FORWARD, Vector3.UP, Vector3.RIGHT],
	]
	for ax in axes:
		var n: Vector3 = ax[0]
		var u: Vector3 = ax[1]
		var v: Vector3 = ax[2]
		var hu := absf(u.dot(h))
		var hv := absf(v.dot(h))
		var hn := absf(n.dot(h))
		var c := center + n * hn
		_quad(st, c - u * hu - v * hv, c + u * hu - v * hv, c + u * hu + v * hv, c - u * hu + v * hv, col)


# Детальная фигурка юнита (ближний LOD): ноги/торс/руки/голова из коробок.
static func unit_figure() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var skin := Color(1, 1, 1)
	var leather := Color(0.45, 0.45, 0.45)
	var metal := Color(0.7, 0.7, 0.7)
	_box(st, Vector3(-0.16, 0.25, 0), Vector3(0.22, 0.5, 0.22), skin)
	_box(st, Vector3(0.16, 0.25, 0), Vector3(0.22, 0.5, 0.22), skin)
	_box(st, Vector3(0, 0.52, 0), Vector3(0.42, 0.22, 0.3), leather)
	_box(st, Vector3(0, 0.82, 0), Vector3(0.6, 0.5, 0.36), skin)
	_box(st, Vector3(-0.42, 1.0, 0), Vector3(0.26, 0.26, 0.3), skin)
	_box(st, Vector3(0.42, 1.0, 0), Vector3(0.26, 0.26, 0.3), skin)
	_box(st, Vector3(-0.46, 0.62, 0), Vector3(0.18, 0.46, 0.18), skin)
	_box(st, Vector3(0.46, 0.62, 0), Vector3(0.18, 0.46, 0.18), skin)
	_box(st, Vector3(-0.46, 0.44, 0), Vector3(0.2, 0.16, 0.2), leather)
	_box(st, Vector3(0.46, 0.44, 0), Vector3(0.2, 0.16, 0.2), leather)
	_box(st, Vector3(0, 1.24, 0), Vector3(0.3, 0.3, 0.3), skin)
	_box(st, Vector3(0, 0.86, 0.19), Vector3(0.2, 0.16, 0.06), metal)
	return st.commit()


# Упрощённая фигурка (средний LOD) — 3 коробки вместо десятка.
static func unit_simple() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var skin := Color(1, 1, 1)
	var leather := Color(0.45, 0.45, 0.45)
	_box(st, Vector3(0, 0.35, 0), Vector3(0.4, 0.7, 0.3), skin)
	_box(st, Vector3(0, 0.5, 0), Vector3(0.42, 0.2, 0.32), leather)
	_box(st, Vector3(0, 0.85, 0), Vector3(0.28, 0.28, 0.28), skin)
	return st.commit()


static var _glb_cache: Dictionary = {}


# Сгенерированная low-poly модель юнита (whole-реконструкция концепта): runtime-
# загрузка GLB без editor-импорта, нормализация к высоте фигурки (~1.4), основание
# на y=0. Цвет/материал даёт рендерер (без покраски текстурой). Кэш на процесс.
# level — ступень LOD-цепочки (retopo_lods.py): 0 ~2000 tris, 1 ~4000, 2 ~8000.
# race — папка ассетов (дефолт oxygen); рендерер передаёт флаг --models-race.
static var _anim_cache: Dictionary = {}


# Сцена со скелетом и клипами idle/walk для гиганта стадии 2 (один инстанс —
# MultiMesh скелеты по инстансам не умеет). null, если аним-GLB ещё нет.
static func unit_anim_scene(race: String = "oxygen") -> Node3D:
	if _anim_cache.has(race):
		return _anim_cache[race]
	var path := "res://assets/models/%s/infantry_lod0_anim.glb" % race
	var scene: Node3D = null
	if FileAccess.file_exists(path):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path, state) == OK:
			scene = doc.generate_scene(state)
			for pl in scene.find_children("*", "AnimationPlayer", true, false):
				for an in pl.get_animation_list():
					pl.get_animation(an).loop_mode = Animation.LOOP_LINEAR
			# Аним-GLB несёт меш высотой 1.0; статичные меши нормализуются к 1.4.
			var mis := scene.find_children("*", "MeshInstance3D", true, false)
			if mis.size() > 0:
				var hh: float = mis[0].get_aabb().size.y
				if hh > 0.001:
					for mi in mis:
						mi.scale = Vector3.ONE * (1.4 / hh)
	_anim_cache[race] = scene
	return scene


# [раса, юнит] для путей ассетов: расовые юниты — свои меши, базовые — oxygen/infantry.
static func unit_key(d) -> Array:
	if d.race != "":
		return [d.race, String(d.id).trim_prefix(d.race + "_")]
	return ["oxygen", "infantry"]


static var _tex_cache: Dictionary = {}
static var _atlas_shader: Shader


# Атлас юнита (запечён retopo_lods, runtime-загрузка без editor-импорта).
static func unit_atlas(race: String, unit: String, level: int) -> Texture2D:
	var key := "%s_%s_%d" % [race, unit, level]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var tex: Texture2D = null
	var path := "res://assets/models/%s/%s_lod%d.png" % [race, unit, level]
	if FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null:
			tex = ImageTexture.create_from_image(img)
	_tex_cache[key] = tex
	return tex


# Атлас + тон команды: палитра рас главная, команда читается оттенком (mix 35%).
static func atlas_mat(tex: Texture2D, instance_color: bool, team: Color) -> ShaderMaterial:
	if _atlas_shader == null:
		_atlas_shader = Shader.new()
		_atlas_shader.code = "shader_type spatial;\nuniform sampler2D atlas : source_color, filter_linear_mipmap;\nuniform float tint = 0.35;\nuniform bool use_instance_color = true;\nuniform vec3 team_color = vec3(1.0);\nvoid fragment() {\n\tvec3 tc = use_instance_color ? COLOR.rgb : team_color;\n\tALBEDO = mix(texture(atlas, UV).rgb, tc, tint);\n\tROUGHNESS = 1.0;\n}\n"
	var sm := ShaderMaterial.new()
	sm.shader = _atlas_shader
	sm.set_shader_parameter("atlas", tex)
	sm.set_shader_parameter("use_instance_color", instance_color)
	sm.set_shader_parameter("team_color", team)
	return sm


static func unit_glb(level: int = 0, race: String = "oxygen", unit: String = "infantry") -> ArrayMesh:
	var key := "%s_%s_%d" % [race, unit, level]
	if _glb_cache.has(key):
		return _glb_cache[key]
	var path := "res://assets/models/%s/%s_lod%d.glb" % [race, unit, level]
	if not FileAccess.file_exists(path):
		path = "res://assets/models/%s/infantry_lod%d.glb" % [race, level]
	if not FileAccess.file_exists(path):
		path = "res://assets/models/oxygen/infantry_lod%d.glb" % level
	if not FileAccess.file_exists(path):
		path = "res://assets/models/oxygen/infantry.glb"
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var mesh: ArrayMesh = null
	if doc.append_from_file(path, state) == OK:
		var scene := doc.generate_scene(state)
		for mi in scene.find_children("*", "MeshInstance3D", true, false):
			mesh = mi.mesh
			break
		scene.free()
	if mesh == null:
		push_warning("unit_glb: не удалось загрузить GLB, fallback на фигурку")
		_glb_cache[key] = unit_figure()
		return _glb_cache[key]
	var bb := mesh.get_aabb()
	var sc := 1.4 / maxf(bb.size.y, 0.001)
	var off := Vector3(-bb.position.x - bb.size.x * 0.5, -bb.position.y, -bb.position.z - bb.size.z * 0.5) * sc
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		verts[i] = verts[i] * sc + off
	arrays[Mesh.ARRAY_VERTEX] = verts
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_glb_cache[key] = out
	return out


# Меш окружения (env_<obj>_vN): нормализация к высоте 1, основание на y=0;
# мировой размер задаёт масштаб из карты (prop_groups), а не фикс 1.4 как у юнитов.
static func env_glb(level: int = 0, race: String = "sulfur", name: String = "") -> ArrayMesh:
	var key := "env_%s_%s_%d" % [race, name, level]
	if _glb_cache.has(key):
		return _glb_cache[key]
	var path := "res://assets/models/%s/%s_lod%d.glb" % [race, name, level]
	var mesh: ArrayMesh = null
	if FileAccess.file_exists(path):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path, state) == OK:
			var scene := doc.generate_scene(state)
			for mi in scene.find_children("*", "MeshInstance3D", true, false):
				mesh = mi.mesh
				break
			scene.free()
	if mesh == null:
		push_warning("env_glb: не удалось загрузить " + path)
		_glb_cache[key] = cube()
		return _glb_cache[key]
	var bb := mesh.get_aabb()
	var sc := 1.0 / maxf(bb.size.y, 0.001)
	var off := Vector3(-bb.position.x - bb.size.x * 0.5, -bb.position.y, -bb.position.z - bb.size.z * 0.5) * sc
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in verts.size():
		verts[i] = verts[i] * sc + off
	arrays[Mesh.ARRAY_VERTEX] = verts
	var out := ArrayMesh.new()
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_glb_cache[key] = out
	return out


# Куб-плейсхолдер расового ростера (юниты/здания новых рас): белая коробка,
# цвет даёт вершинный цвет инстанса; основание на y=0, масштаб задаёт рендерер.
static func cube() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_box(st, Vector3(0, 0.5, 0), Vector3(0.8, 1.0, 0.8), Color(1, 1, 1))
	return st.commit()


# Дальний LOD: один квад; рендерер ориентирует его базисом камеры (билборд).
static func billboard() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var col := Color(1, 1, 1)
	_quad(st, Vector3(-0.3, 0, 0), Vector3(0.3, 0, 0), Vector3(0.3, 1.0, 0), Vector3(-0.3, 1.0, 0), col)
	return st.commit()


static func _cone(st: SurfaceTool, base_y: float, radius: float, height: float, seg: int, col: Color) -> void:
	var apex := Vector3(0, base_y + height, 0)
	var base_c := Vector3(0, base_y, 0)
	for k in seg:
		var a0 := TAU * k / seg
		var a1 := TAU * (k + 1) / seg
		var b0 := Vector3(cos(a0) * radius, base_y, sin(a0) * radius)
		var b1 := Vector3(cos(a1) * radius, base_y, sin(a1) * radius)
		_tri(st, b1, b0, apex, col)
		_tri(st, b0, b1, base_c, col)


static func _cylinder(st: SurfaceTool, base_y: float, radius: float, height: float, seg: int, col: Color) -> void:
	for k in seg:
		var a0 := TAU * k / seg
		var a1 := TAU * (k + 1) / seg
		var b0 := Vector3(cos(a0) * radius, base_y, sin(a0) * radius)
		var b1 := Vector3(cos(a1) * radius, base_y, sin(a1) * radius)
		var t0 := b0 + Vector3(0, height, 0)
		var t1 := b1 + Vector3(0, height, 0)
		_quad(st, b1, b0, t0, t1, col)


# Хвойное дерево: ствол-цилиндр + три яруса конусов, всё 6-гранное.
static func conifer() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := Color(0.45, 0.32, 0.22)
	var leaf := Color(0.30, 0.42, 0.24)
	_cylinder(st, 0.0, 0.12, 0.6, 6, trunk)
	_cone(st, 0.4, 0.8, 1.0, 6, leaf)
	_cone(st, 1.0, 0.6, 0.9, 6, leaf)
	_cone(st, 1.5, 0.4, 0.8, 6, leaf)
	return st.commit()


# Камень: икосаэдр (вершины через золотое сечение), спроецированный на сферу.
static func rock() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var t := (1.0 + sqrt(5.0)) / 2.0
	var v: Array[Vector3] = [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1),
	]
	for i in v.size():
		v[i] = v[i].normalized()
	var faces := [
		[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
		[1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
		[4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
	]
	var col := Color(0.55, 0.55, 0.52)
	for f in faces:
		var a := v[f[0]]
		var b := v[f[1]]
		var c := v[f[2]]
		var n := (b - a).cross(c - a)
		if n.dot(a) < 0.0:
			_tri(st, a, c, b, col)
		else:
			_tri(st, a, b, c, col)
	return st.commit()


# Сфера планеты с плоскими нормалями; цвет каждой вершины даёт col_fn(направление).
static func faceted_sphere(radius: float, rings: int, seg: int, col_fn: Callable = Callable()) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for iy in rings:
		var lat0 := (0.5 - iy / float(rings)) * PI
		var lat1 := (0.5 - (iy + 1) / float(rings)) * PI
		for ix in seg:
			var lon0 := (ix / float(seg) - 0.5) * TAU
			var lon1 := ((ix + 1) / float(seg) - 0.5) * TAU
			var a := Vector3(cos(lat0) * sin(lon0), sin(lat0), cos(lat0) * cos(lon0)) * radius
			var b := Vector3(cos(lat0) * sin(lon1), sin(lat0), cos(lat0) * cos(lon1)) * radius
			var c := Vector3(cos(lat1) * sin(lon1), sin(lat1), cos(lat1) * cos(lon1)) * radius
			var d := Vector3(cos(lat1) * sin(lon0), sin(lat1), cos(lat1) * cos(lon0)) * radius
			var ua := Vector2(lon0 / TAU + 0.5, 0.5 - lat0 / PI)
			var ub := Vector2(lon1 / TAU + 0.5, 0.5 - lat0 / PI)
			var uc := Vector2(lon1 / TAU + 0.5, 0.5 - lat1 / PI)
			var ud := Vector2(lon0 / TAU + 0.5, 0.5 - lat1 / PI)
			var ca: Color = col_fn.call(a.normalized()) if col_fn.is_valid() else Color(1, 1, 1)
			var cb: Color = col_fn.call(b.normalized()) if col_fn.is_valid() else Color(1, 1, 1)
			var cc: Color = col_fn.call(c.normalized()) if col_fn.is_valid() else Color(1, 1, 1)
			var cd: Color = col_fn.call(d.normalized()) if col_fn.is_valid() else Color(1, 1, 1)
			_tri_uv_col(st, a, d, c, ua, ud, uc, ca, cd, cc)
			_tri_uv_col(st, a, c, b, ua, uc, ub, ca, cc, cb)
	return st.commit()


# Треугольник с UV и индивидуальным цветом вершин (для сферы с градиентом биомов).
static func _tri_uv_col(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, ca: Color, cb: Color, cc: Color) -> void:
	var n := (b - a).cross(c - a).normalized()
	st.set_color(ca)
	st.set_normal(n)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_color(cb)
	st.set_normal(n)
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_color(cc)
	st.set_normal(n)
	st.set_uv(uc)
	st.add_vertex(c)


# Треугольник с UV и белым цветом (вариант без раскраски); сейчас не используется.
static func _tri_uv(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ua: Vector2, ub: Vector2, uc: Vector2) -> void:
	var n := (b - a).cross(c - a).normalized()
	st.set_color(Color(1, 1, 1))
	st.set_normal(n)
	st.set_uv(ua)
	st.add_vertex(a)
	st.set_normal(n)
	st.set_uv(ub)
	st.add_vertex(b)
	st.set_normal(n)
	st.set_uv(uc)
	st.add_vertex(c)
