# Генерация карты боя (сетка 450x450 = мир 900x900, в 3 раза больше прежней 300x300):
# дороги от ворот к центру, реки только с бродами, препятствия с проходами и связностью.
# Детерминирована по map_seed. Мировой масштаб фич прежний: решётки шума ×3, меандры рек
# и ширина дорог в клетках не менялись. Плотности/реки — из Balance (data/balance/cells.json).
# Читают Battle/UnitSim (проходимость, высоты) и main.gd (меш рельефа, декорации).
class_name GameMap
extends RefCounted

const CELL := 2.0
const N := 450
const HALF := 450.0
const CASTLE_CLEAR := 8
# Меш рельефа строится с шагом 2 клетки (фасетки 4u): 9x клеток карты не должны давать 9x меш.
const MESH_STRIDE := 2

enum T { GRASS, ROAD, WATER, FORD, TREE, ROCK }

var terrain := PackedByteArray()
var heights := PackedFloat32Array()
var road_dist := PackedInt32Array()
var gates: Array[Vector2] = []
var tree_xforms: Array[Transform3D] = []
var rock_xforms: Array[Transform3D] = []
# Готовая (не процедурная) карта: группы объектов env_* по ключам меша + раса папки.
var prop_groups: Dictionary = {}
var prop_race: String = ""
var seed_used: int = 0
var biome: int = PlanetSurface.Biome.LAND
var _bdefaults: Dictionary = {}


# Конвейер генерации; порядок важен: дороги -> реки -> связность -> высоты -> декор.
# hex_cfg — оверрайды конкретного гекса из data/balance/cells.json (плотности/реки).
# biome_defaults непустой -> генерация не трогает autoload Balance (безопасно в фоновом потоке).
func generate(map_seed: int, p_biome: int = PlanetSurface.Biome.LAND, hex_cfg: Dictionary = {}, biome_defaults: Dictionary = {}) -> void:
	if biome_defaults.is_empty():
		Balance.ensure_loaded()
	seed_used = map_seed
	biome = p_biome
	_bdefaults = biome_defaults if not biome_defaults.is_empty() else Balance.biome_cfg(_biome_key())
	var rng := RandomNumberGenerator.new()
	rng.seed = map_seed
	terrain.resize(N * N)
	terrain.fill(T.GRASS)
	heights.resize((N + 1) * (N + 1))
	gates = [Vector2(0, -HALF + 4.0), Vector2(0, HALF - 4.0), Vector2(-HALF + 4.0, 0), Vector2(HALF - 4.0, 0)]
	var center := Vector2(N * 0.5, N * 0.5)
	_carve_roads(rng, center)
	_carve_rivers(rng, hex_cfg)
	_bfs_roads()
	_scatter_obstacles(rng, center, hex_cfg)
	_prune_pockets()
	_seal_unreachable()
	# Чистка карманов ДО прорезей: иначе она расщепляет кластеры после прорезей
	# и плотные ядра снова остаются без двух свободных коридоров.
	_prune_pockets()
	# Прорези и чистка карманов порождают работу друг для друга (прорезь вскрывает
	# карман, чистка расщепляет кластер) — итерируем до неподвижной точки.
	# Множество препятствий только убывает, поэтому сходимость гарантирована.
	var changed: Array[Vector2i] = []
	for _iter in 4:
		var before := terrain.duplicate()
		var seeds := changed.duplicate()
		changed.clear()
		_carve_passages(rng, changed)
		seeds.append_array(changed)
		_prune_pockets(seeds, changed)
		if terrain == before:
			break
	_build_heights(rng, center)
	_place_props(rng)


# Загрузка готовой карты (data/maps/<name>.json): проходимость RLE, высоты, ворота,
# группы объектов env_*. Рельеф и объекты авторены вместе (tools/maps/make_*_map.py).
func load_handcrafted(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var d = JSON.parse_string(f.get_as_text())
	if typeof(d) != TYPE_DICTIONARY:
		return false
	prop_race = str(d.get("race", ""))
	match str(d.get("biome", "LAND")):
		"RUIN":
			biome = PlanetSurface.Biome.RUIN
		"SHORE":
			biome = PlanetSurface.Biome.SHORE
		_:
			biome = PlanetSurface.Biome.LAND
	terrain.resize(N * N)
	var i := 0
	for run in d.get("terrain_rle", []):
		var t := int(run[0])
		var cnt := int(run[1])
		for k in cnt:
			terrain[i] = t
			i += 1
	heights = PackedFloat32Array(d.get("heights", []))
	gates.clear()
	for g in d.get("gates", []):
		gates.append(Vector2(g[0], g[1]))
	_bfs_roads()
	tree_xforms.clear()
	rock_xforms.clear()
	prop_groups.clear()
	for key in d.get("prop_groups", {}):
		var xf: Array[Transform3D] = []
		for e in d["prop_groups"][key]:
			var p := Vector2(e[0], e[1])
			var h := height_at(p)
			var b := Basis(Vector3.UP, e[2]).scaled(Vector3.ONE * e[3])
			xf.append(Transform3D(b, Vector3(p.x, h, p.y)))
		prop_groups[key] = xf
	seed_used = 0
	return true


# Мировая точка -> индекс клетки сетки (с клампом по краям).
func cell_of(p: Vector2) -> Vector2i:
	var c := Vector2i(int(floor((p.x + HALF) / CELL)), int(floor((p.y + HALF) / CELL)))
	return Vector2i(clampi(c.x, 0, N - 1), clampi(c.y, 0, N - 1))


func cell_center(c: Vector2i) -> Vector2:
	return Vector2((c.x + 0.5) * CELL - HALF, (c.y + 0.5) * CELL - HALF)


# Тип клетки; за пределами карты — вода (непроходимая граница).
func at(c: Vector2i) -> int:
	if c.x < 0 or c.y < 0 or c.x >= N or c.y >= N:
		return T.WATER
	return terrain[c.y * N + c.x]


# Непроходимость для юнитов и размещения башен: вода/дерево/камень + край арены.
func blocked(p: Vector2) -> bool:
	if absf(p.x) > HALF - 1.0 or absf(p.y) > HALF - 1.0:
		return true
	var t := at(cell_of(p))
	return t == T.WATER or t == T.TREE or t == T.ROCK


# Билинейная интерполяция высот по 4 углам клетки — плавный рельеф для юнитов.
func height_at(p: Vector2) -> float:
	var u := clampf((p.x + HALF) / CELL, 0.0, N - 0.001)
	var v := clampf((p.y + HALF) / CELL, 0.0, N - 0.001)
	var x0 := int(floor(u))
	var y0 := int(floor(v))
	var fx := u - x0
	var fy := v - y0
	var i := y0 * (N + 1) + x0
	var h00 := heights[i]
	var h10 := heights[i + 1]
	var h01 := heights[i + N + 1]
	var h11 := heights[i + N + 2]
	return lerpf(lerpf(h00, h10, fx), lerpf(h01, h11, fx), fy)


# Ближайшая свободная точка: кольца из 8 направлений с растущим радиусом.
func free_pos(p: Vector2) -> Vector2:
	if not blocked(p):
		return p
	for r in range(1, 25):
		for k in 8:
			var ang := TAU * k / 8.0
			var q := p + Vector2(cos(ang), sin(ang)) * r * 2.0
			q = Vector2(clampf(q.x, -HALF + 2.0, HALF - 2.0), clampf(q.y, -HALF + 2.0, HALF - 2.0))
			if not blocked(q):
				return q
	return p


# Градиент к дороге (по BFS-дистанции): юниты рядом с дорогой слегка тянутся к ней.
func road_pull(p: Vector2) -> Vector2:
	var c := cell_of(p)
	var d := road_dist[c.y * N + c.x]
	if d <= 0 or d > 6:
		return Vector2.ZERO
	var dw := road_dist[c.y * N + maxi(0, c.x - 1)]
	var de := road_dist[c.y * N + mini(N - 1, c.x + 1)]
	var dn := road_dist[maxi(0, c.y - 1) * N + c.x]
	var ds := road_dist[mini(N - 1, c.y + 1) * N + c.x]
	var g := Vector2(float(dw - de), float(dn - ds))
	if g.length_squared() < 0.001:
		return Vector2.ZERO
	return g.normalized() * (1.0 - d / 6.0)


# Извилистые дороги (синусоидальное смещение) от 4 ворот к центру, шириной 3 клетки.
func _carve_roads(rng: RandomNumberGenerator, center: Vector2) -> void:
	for gate in gates:
		var gc := Vector2((gate.x + HALF) / CELL, (gate.y + HALF) / CELL)
		var dir := (gc - center).normalized()
		var perp := Vector2(-dir.y, dir.x)
		var phase := rng.randf_range(0.0, TAU)
		var amp := rng.randf_range(3.0, 7.0)
		for s in 720:
			var t := s / 719.0
			var base := center.lerp(gc, t)
			var off := perp * sin(t * TAU * 1.5 + phase) * amp * sin(t * PI)
			var c := Vector2i(roundi(base.x + off.x), roundi(base.y + off.y))
			for dx in range(-1, 2):
				for dy in range(-1, 2):
					var q := c + Vector2i(dx, dy)
					if q.x >= 0 and q.y >= 0 and q.x < N and q.y < N:
						terrain[q.y * N + q.x] = T.ROAD


# Ключ биома для конфигов Balance (плотности рельефа/реки).
func _biome_key() -> String:
	match biome:
		PlanetSurface.Biome.SHORE:
			return "shore"
		PlanetSurface.Biome.RUIN:
			return "ruin"
	return "land"


# Реки с изгибами; пересечение с дорогой становится бродом (правило: реки только с бродами).
# Количество рек — из Balance (дефолты: land 1-2, shore 2-3, ruin 1); randi расходуется как раньше.
func _carve_rivers(rng: RandomNumberGenerator, hex_cfg: Dictionary = {}) -> void:
	var bc := _bdefaults
	var rmin := int(hex_cfg.get("rivers_min", bc["rivers_min"]))
	var rmax := int(hex_cfg.get("rivers_max", bc["rivers_max"]))
	var count := rmin + (rng.randi() % maxi(1, rmax - rmin + 1))
	for r in count:
		var horizontal := rng.randf() < 0.5
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		var line := N * 0.5 + side * rng.randf_range(75.0, 165.0)
		var phase := rng.randf_range(0.0, TAU)
		for s in N:
			var bend := sin(s * 0.05 + phase) * 5.0 + sin(s * 0.013 + phase * 2.0) * 4.0
			var a := int(clampf(line + bend, 2.0, N - 4.0))
			for w in 3:
				var c := Vector2i(s, a + w) if horizontal else Vector2i(a + w, s)
				var idx := c.y * N + c.x
				# Брод не смывается водой соседних строк реки (иначе патч 5x5 уничтожается
				# собственными строками s±1/s±2 и берега разъезжаются — ворота запечатываются).
				if terrain[idx] == T.ROAD or terrain[idx] == T.FORD:
					for dx in range(-2, 3):
						for dy in range(-2, 3):
							var q := c + Vector2i(dx, dy)
							if q.x >= 0 and q.y >= 0 and q.x < N and q.y < N:
								terrain[q.y * N + q.x] = T.FORD
				else:
					terrain[idx] = T.WATER


# BFS-дистанция от дорог/бродов до каждой клетки (для road_pull и запрета препятствий у дорог).
func _bfs_roads() -> void:
	road_dist.resize(N * N)
	road_dist.fill(9999)
	var queue: Array[Vector2i] = []
	for i in N * N:
		if terrain[i] == T.ROAD or terrain[i] == T.FORD:
			road_dist[i] = 0
			queue.append(Vector2i(i % N, i / N))
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		var d := road_dist[c.y * N + c.x]
		for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var q: Vector2i = c + off
			if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N:
				continue
			var qi: int = q.y * N + q.x
			if road_dist[qi] > d + 1:
				road_dist[qi] = d + 1
				queue.append(q)


# Деревья/камни по шуму с плотностью из Balance (биом + оверрайды гекса); не ставятся у дорог и в зоне замка.
func _scatter_obstacles(rng: RandomNumberGenerator, center: Vector2, hex_cfg: Dictionary = {}) -> void:
	var nt := _noise_grid(rng, 30)
	var nr := _noise_grid(rng, 42)
	var bc := _bdefaults
	var tree_thr := float(hex_cfg.get("tree_threshold", bc["tree_threshold"]))
	var tree_p := float(hex_cfg.get("tree_probability", bc["tree_probability"]))
	var rock_thr := float(hex_cfg.get("rock_threshold", bc["rock_threshold"]))
	var rock_p := float(hex_cfg.get("rock_probability", bc["rock_probability"]))
	for y in N:
		for x in N:
			var i := y * N + x
			if terrain[i] != T.GRASS:
				continue
			var c := Vector2(x, y)
			if c.distance_to(center) < CASTLE_CLEAR:
				continue
			if road_dist[i] <= 2:
				continue
			var u := x / float(N)
			var v := y / float(N)
			if _sample(nt, 30, u, v) > tree_thr and rng.randf() < tree_p:
				terrain[i] = T.TREE
			elif _sample(nr, 42, u, v) > rock_thr and rng.randf() < rock_p:
				terrain[i] = T.ROCK


# Сколько свободных «коридоров» (строк/столбцов без препятствий) вокруг кластера.
func _clear_lines(type: int, x0: int, x1: int, y0: int, y1: int) -> int:
	var clear := 0
	for row in range(y0 - 1, y1 + 2):
		var ok := true
		for x in range(x0, x1 + 1):
			if at(Vector2i(x, row)) == type:
				ok = false
				break
		if ok:
			clear += 1
	for col in range(x0 - 1, x1 + 2):
		var ok2 := true
		for y in range(y0, y1 + 1):
			if at(Vector2i(col, y)) == type:
				ok2 = false
				break
		if ok2:
			clear += 1
	return clear


# Прорезает проходы в крупных кластерах препятствий, чтобы карта не стала лабиринтом.
func _carve_passages(rng: RandomNumberGenerator, changed: Array[Vector2i] = []) -> void:
	# Один проход за вызов: цепочки кластеров добирает внешний цикл до неподвижной точки.
	for round_n in 1:
		for type in [T.TREE, T.ROCK]:
			var seen := PackedByteArray()
			seen.resize(N * N)
			for i in N * N:
				if seen[i] == 1 or terrain[i] != type:
					continue
				var queue: Array[Vector2i] = [Vector2i(i % N, i / N)]
				seen[i] = 1
				var head := 0
				var size := 0
				var x0 := N
				var x1 := 0
				var y0 := N
				var y1 := 0
				while head < queue.size():
					var c := queue[head]
					head += 1
					size += 1
					x0 = mini(x0, c.x)
					x1 = maxi(x1, c.x)
					y0 = mini(y0, c.y)
					y1 = maxi(y1, c.y)
					for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var q := c + off
						if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N:
							continue
						var qi := q.y * N + q.x
						if seen[qi] == 0 and terrain[qi] == type:
							seen[qi] = 1
							queue.append(q)
				if size < 10:
					continue
				# Прорезаем только кластеры без 2+ свободных коридоров (иначе неподвижная
				# точка цикла прорези/чистка недостижима). Fill-порог убран: разреженные
				# отростки занижали плотность bbox, и плотное ядро оставалось без прорезей.
				if _clear_lines(type, x0, x1, y0, y1) >= 2:
					continue
				for x in range(x0 - 2, x1 + 3):
					for row in [y0 - 1, y1 + 1]:
						var q := Vector2i(x, row)
						if q.x >= 0 and q.y >= 0 and q.x < N and q.y < N and terrain[q.y * N + q.x] == type:
							terrain[q.y * N + q.x] = T.GRASS
							changed.append(q)
				for y in range(y0 - 2, y1 + 3):
					for col in [x0 - 1, x1 + 1]:
						var q2 := Vector2i(col, y)
						if q2.x >= 0 and q2.y >= 0 and q2.x < N and q2.y < N and terrain[q2.y * N + q2.x] == type:
							terrain[q2.y * N + q2.x] = T.GRASS
							changed.append(q2)
				var count := 2 + rng.randi() % 2
				var horizontal := rng.randf() < 0.5
				for k in count:
					if horizontal:
						var row := y0 + int((y1 - y0 + 1) * (k + 0.5) / count)
						for x in range(x0 - 1, x1 + 2):
							for w in 2:
								var q := Vector2i(x, row + w)
								if q.x >= 0 and q.y >= 0 and q.x < N and q.y < N and terrain[q.y * N + q.x] == type:
									terrain[q.y * N + q.x] = T.GRASS
									changed.append(q)
					else:
						var col := x0 + int((x1 - x0 + 1) * (k + 0.5) / count)
						for y in range(y0 - 1, y1 + 2):
							for w in 2:
								var q := Vector2i(col + w, y)
								if q.x >= 0 and q.y >= 0 and q.x < N and q.y < N and terrain[q.y * N + q.x] == type:
									terrain[q.y * N + q.x] = T.GRASS
									changed.append(q)


# Убирает «острия» препятствий, запирающие карманы: свободная клетка с >=6 соседями-препятствиями.
# Очередь: очищенное острие само становится кандидатом (цепочка карманов), поэтому
# сходимость полная и локальная — без повторных полных сканов сетки.
func _prune_pockets(seeds: Array[Vector2i] = [], changed: Array[Vector2i] = []) -> void:
	var queue: Array[Vector2i] = []
	if seeds.is_empty():
		for y in N:
			for x in N:
				var c := Vector2i(x, y)
				if _pocket_tip(c).x >= 0:
					queue.append(c)
	else:
		# Инкрементально: кандидаты только вокруг изменённых клеток (полный скан 450x450 дорог).
		var queued: Dictionary = {}
		for s in seeds:
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					var c := Vector2i(s.x + dx, s.y + dy)
					if c.x < 0 or c.y < 0 or c.x >= N or c.y >= N or queued.has(c):
						continue
					queued[c] = true
					if _pocket_tip(c).x >= 0:
						queue.append(c)
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		var tip := _pocket_tip(c)
		if tip.x < 0:
			continue
		terrain[tip.y * N + tip.x] = T.GRASS
		changed.append(tip)
		# Карман теряет одно препятствие за шаг — проверяем его снова, пока cnt >= 6.
		queue.append(c)
		queue.append(tip)


# Острие кармана для свободной клетки: препятствие-сосед с минимумом своих препятствий.
func _pocket_tip(c: Vector2i) -> Vector2i:
	var t := terrain[c.y * N + c.x]
	if t == T.TREE or t == T.ROCK or t == T.WATER:
		return Vector2i(-1, -1)
	var cnt := 0
	var tip := Vector2i(-1, -1)
	var tip_score := 99
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var q := Vector2i(c.x + dx, c.y + dy)
			if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N:
				continue
			var qt := terrain[q.y * N + q.x]
			if qt == T.TREE or qt == T.ROCK:
				cnt += 1
				var score := _obstacle_neighbors(q)
				if score < tip_score:
					tip_score = score
					tip = q
	if cnt >= 6:
		return tip
	return Vector2i(-1, -1)


# BFS от центра: недостижимые свободные клетки превращаются в камень — никаких изолированных зон.
func _seal_unreachable() -> void:
	var seen := PackedByteArray()
	seen.resize(N * N)
	var start := Vector2i(N / 2, N / 2)
	var queue: Array[Vector2i] = [start]
	seen[start.y * N + start.x] = 1
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var q := c + off
			if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N:
				continue
			var qi := q.y * N + q.x
			if seen[qi] == 1:
				continue
			var t := terrain[qi]
			if t == T.WATER or t == T.TREE or t == T.ROCK:
				continue
			seen[qi] = 1
			queue.append(q)
	for i in N * N:
		var t := terrain[i]
		if t != T.WATER and t != T.TREE and t != T.ROCK and seen[i] == 0:
			terrain[i] = T.ROCK


func _obstacle_neighbors(c: Vector2i) -> int:
	var cnt := 0
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var q := c + Vector2i(dx, dy)
			if q.x < 0 or q.y < 0 or q.x >= N or q.y >= N:
				continue
			var qt := terrain[q.y * N + q.x]
			if qt == T.TREE or qt == T.ROCK:
				cnt += 1
	return cnt


# Рельеф из двух шумов; дороги/замок сглаживаются маской, вода опускается ниже нуля.
func _build_heights(rng: RandomNumberGenerator, center: Vector2) -> void:
	var n1 := _noise_grid(rng, 24)
	var n2 := _noise_grid(rng, 60)
	var amp := 3.0
	match biome:
		PlanetSurface.Biome.RUIN:
			amp = 4.5
		PlanetSurface.Biome.SHORE:
			amp = 1.8
	for y in N + 1:
		for x in N + 1:
			var u := x / float(N)
			var v := y / float(N)
			var h := (_sample(n1, 24, u, v) * 0.7 + _sample(n2, 60, u, v) * 0.3) * amp
			var flat := 0.0
			var water := false
			for dy in range(-1, 1):
				for dx in range(-1, 1):
					var cx := clampi(x + dx, 0, N - 1)
					var cy := clampi(y + dy, 0, N - 1)
					var t := terrain[cy * N + cx]
					if t == T.ROAD or t == T.FORD:
						flat += 1.0
					if t == T.WATER:
						water = true
					var ddx := cx - center.x
					var ddy := cy - center.y
					if ddx * ddx + ddy * ddy < CASTLE_CLEAR * CASTLE_CLEAR:
						flat += 1.0
			# flat считает и дорогу, и зону замка (до 8), поэтому mask без клампа уходит в минус
			# и выворачивает рельеф в яму у замка: серая плита тумана (y=-0.5) торчит сквозь неё.
			var mask := clampf(1.0 - flat / 4.0, 0.0, 1.0)
			h *= mask
			if water:
				h = -0.3
			heights[y * (N + 1) + x] = h


# Случайные трансформы деревьев/камней для MultiMesh-декораций в main.gd.
func _place_props(rng: RandomNumberGenerator) -> void:
	tree_xforms.clear()
	rock_xforms.clear()
	for y in N:
		for x in N:
			var t := terrain[y * N + x]
			if t != T.TREE and t != T.ROCK:
				continue
			var p := cell_center(Vector2i(x, y))
			var h := height_at(p)
			if t == T.TREE:
				var s := rng.randf_range(0.8, 1.4)
				tree_xforms.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3.ONE * s), Vector3(p.x, h, p.y)))
			else:
				var s := rng.randf_range(0.7, 1.8)
				rock_xforms.append(Transform3D(Basis(Vector3.UP, rng.randf_range(0, TAU)).scaled(Vector3(s, s * 0.7, s)), Vector3(p.x, h + 0.2, p.y)))


# Меш рельефа: 2 треугольника на квад MESH_STRIDE клеток, цвет по типу/биому, плоские нормали.
func build_terrain_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for y in range(0, N, MESH_STRIDE):
		for x in range(0, N, MESH_STRIDE):
			var x2 := x + MESH_STRIDE
			var y2 := y + MESH_STRIDE
			var col := _vertex_color(x, y)
			var p00 := Vector3(x * CELL - HALF, heights[y * (N + 1) + x], y * CELL - HALF)
			var p10 := Vector3(x2 * CELL - HALF, heights[y * (N + 1) + x2], y * CELL - HALF)
			var p01 := Vector3(x * CELL - HALF, heights[y2 * (N + 1) + x], y2 * CELL - HALF)
			var p11 := Vector3(x2 * CELL - HALF, heights[y2 * (N + 1) + x2], y2 * CELL - HALF)
			var n1 := (p11 - p00).cross(p10 - p00).normalized()
			var n2 := (p01 - p00).cross(p11 - p00).normalized()
			st.set_color(col)
			st.set_normal(n1)
			st.add_vertex(p00)
			st.set_normal(n1)
			st.add_vertex(p10)
			st.set_normal(n1)
			st.add_vertex(p11)
			st.set_normal(n2)
			st.add_vertex(p00)
			st.set_normal(n2)
			st.add_vertex(p11)
			st.set_normal(n2)
			st.add_vertex(p01)
	return st.commit()


func _vertex_color(x: int, y: int) -> Color:
	var t := at(Vector2i(x, y))
	var h := heights[y * (N + 1) + x]
	var shade := 0.85 + h * 0.05
	match t:
		T.WATER:
			match biome:
				PlanetSurface.Biome.RUIN:
					return Color(0.25, 0.32, 0.36)
				PlanetSurface.Biome.SHORE:
					return Color(0.35, 0.55, 0.60)
				_:
					return Color(0.306, 0.490, 0.549)
		T.FORD:
			match biome:
				PlanetSurface.Biome.RUIN:
					return Color(0.62, 0.56, 0.48)
				_:
					return Color(0.788, 0.690, 0.541)
		T.ROAD:
			match biome:
				PlanetSurface.Biome.RUIN:
					return Color(0.48, 0.46, 0.42)
				PlanetSurface.Biome.SHORE:
					return Color(0.66, 0.57, 0.42)
				_:
					return Color(0.541, 0.451, 0.333)
		_:
			match biome:
				PlanetSurface.Biome.RUIN:
					return Color(0.545 * shade, 0.545 * shade, 0.518 * shade)
				PlanetSurface.Biome.SHORE:
					return Color(0.72 * shade, 0.66 * shade, 0.45 * shade)
				_:
					return Color(0.486 * shade, 0.604 * shade, 0.314 * shade)


# Решётка случайных значений для value-шума (детерминирована seed'ом).
func _noise_grid(rng: RandomNumberGenerator, lattice: int) -> PackedFloat32Array:
	var g := PackedFloat32Array()
	g.resize((lattice + 1) * (lattice + 1))
	for i in g.size():
		g[i] = rng.randf()
	return g


# Value-шум: билинейная выборка решётки со smoothstep-сглаживанием дробных координат.
func _sample(g: PackedFloat32Array, lattice: int, u: float, v: float) -> float:
	var x := clampf(u, 0.0, 0.9999) * lattice
	var y := clampf(v, 0.0, 0.9999) * lattice
	var x0 := int(floor(x))
	var y0 := int(floor(y))
	var fx := x - x0
	var fy := y - y0
	fx = fx * fx * (3.0 - 2.0 * fx)
	fy = fy * fy * (3.0 - 2.0 * fy)
	var i := y0 * (lattice + 1) + x0
	var a := lerpf(g[i], g[i + 1], fx)
	var b := lerpf(g[i + lattice + 1], g[i + lattice + 2], fx)
	return lerpf(a, b, fy)
