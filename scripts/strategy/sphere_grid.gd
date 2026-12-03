# Сферическая гекс-сетка (полиэдр Гольдберга): икосаэдр, subdivided с частотой f,
# двойственная сетка — центры клеток = вершины подразделения, сосеи = рёбра.
# Покрывает ВСЮ сферу; 12 пятиугольников (вершины икосаэдра) математически неизбежны.
# Число клеток = 10*f^2 + 2 (f=6 -> 362). Детерминирована: порядок обхода фиксирован.
class_name SphereGrid
extends RefCounted

var freq: int = 6
var count: int = 0
var centers := PackedVector3Array()
var coords: Array[Vector2i] = []
var neighbor_ids: Array[PackedInt32Array] = []
var corners: Array[PackedVector3Array] = []
var pentagon := PackedByteArray()


func _init(f: int = 6) -> void:
	freq = maxi(1, f)
	_build()


# Икосаэдр: 12 вершин, 20 граней (классическая индексация с согласованным обходом).
static func _icosa_verts() -> Array[Vector3]:
	var p := (1.0 + sqrt(5.0)) / 2.0
	var raw := [
		Vector3(-1, p, 0), Vector3(1, p, 0), Vector3(-1, -p, 0), Vector3(1, -p, 0),
		Vector3(0, -1, p), Vector3(0, 1, p), Vector3(0, -1, -p), Vector3(0, 1, -p),
		Vector3(p, 0, -1), Vector3(p, 0, 1), Vector3(-p, 0, -1), Vector3(-p, 0, 1),
	]
	var out: Array[Vector3] = []
	for v in raw:
		out.append(v.normalized())
	return out


static func _icosa_faces() -> Array:
	return [
		[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
		[1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
		[3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
		[4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
	]


# Ключ позиции для склейки общих вершин между гранями (точки на рёбрах считаются
# из разных граней и отличаются на ~1e-16; квантование 1e-5 их объединяет).
static func _key(p: Vector3) -> Vector3i:
	return Vector3i(int(round(p.x * 100000.0)), int(round(p.y * 100000.0)), int(round(p.z * 100000.0)))


func _build() -> void:
	var iv := _icosa_verts()
	var faces := _icosa_faces()
	var f := freq
	var by_key: Dictionary = {}
	var adj: Array[Dictionary] = []
	var incident: Array = []
	for fi in faces.size():
		var a: Vector3 = iv[faces[fi][0]]
		var b: Vector3 = iv[faces[fi][1]]
		var c: Vector3 = iv[faces[fi][2]]
		# Локальная решётка грани: (i,j), i+j <= f; индекс i*(f+1)+j.
		var local := PackedInt32Array()
		local.resize((f + 1) * (f + 1))
		local.fill(-1)
		var seq := 0
		for i in range(f + 1):
			for j in range(f + 1 - i):
				var p := (a + (b - a) * (float(i) / f) + (c - a) * (float(j) / f)).normalized()
				var k := _key(p)
				var gid: int
				if by_key.has(k):
					gid = by_key[k]
				else:
					gid = centers.size()
					by_key[k] = gid
					centers.append(p)
					coords.append(Vector2i(fi, seq))
					adj.append({})
					incident.append([])
					pentagon.append(1 if (i == 0 and j == 0) or (i == f and j == 0) or (i == 0 and j == f) else 0)
				local[i * (f + 1) + j] = gid
				seq += 1
		# Треугольники подразделения: вверх (i,j),(i+1,j),(i,j+1); вниз (i+1,j),(i,j+1),(i+1,j+1).
		for i in range(f):
			for j in range(f - i):
				var v00 := local[i * (f + 1) + j]
				var v10 := local[(i + 1) * (f + 1) + j]
				var v01 := local[i * (f + 1) + j + 1]
				_add_tri(adj, incident, v00, v10, v01)
				if i + j <= f - 2:
					var v11 := local[(i + 1) * (f + 1) + j + 1]
					_add_tri(adj, incident, v10, v01, v11)
	count = centers.size()
	neighbor_ids.resize(count)
	corners.resize(count)
	for i in count:
		var ns := PackedInt32Array()
		for nid in adj[i]:
			ns.append(int(nid))
		ns.sort()
		neighbor_ids[i] = ns
		corners[i] = _cell_corners(i, incident[i])
		pentagon[i] = 1 if ns.size() == 5 else 0


func _add_tri(adj: Array[Dictionary], incident: Array, a: int, b: int, c: int) -> void:
	adj[a][b] = true
	adj[a][c] = true
	adj[b][a] = true
	adj[b][c] = true
	adj[c][a] = true
	adj[c][b] = true
	incident[a].append([a, b, c])
	incident[b].append([a, b, c])
	incident[c].append([a, b, c])


# Углы клетки = центроиды прилегающих треугольников, отсортированные по углу
# в касательной плоскости (иначе обход вершин меша будет «звездой»).
func _cell_corners(i: int, tris: Array) -> PackedVector3Array:
	var ctr := centers[i]
	var x := Vector3.UP.cross(ctr)
	if x.length_squared() < 1e-6:
		x = Vector3.RIGHT.cross(ctr)
	x = x.normalized()
	var y := ctr.cross(x).normalized()
	var pts: Array[Vector3] = []
	for t in tris:
		var cen := (centers[t[0]] + centers[t[1]] + centers[t[2]]).normalized()
		pts.append(cen)
	pts.sort_custom(func(p: Vector3, q: Vector3) -> bool:
		var dp := p - ctr
		var dq := q - ctr
		return atan2(dp.dot(y), dp.dot(x)) < atan2(dq.dot(y), dq.dot(x)))
	var out := PackedVector3Array()
	for p in pts:
		out.append(p)
	return out


# Ближайшая клетка к направлению (пикинг на планете): линейный проход по центрам.
func cell_at_dir(dir: Vector3) -> int:
	var best := 0
	var bd := -2.0
	for i in count:
		var d := centers[i].dot(dir)
		if d > bd:
			bd = d
			best = i
	return best
