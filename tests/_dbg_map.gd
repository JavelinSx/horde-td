extends SceneTree


func _enclosed(m: GameMap) -> int:
	var n := GameMap.N
	var cnt_total := 0
	for y in range(1, n - 1):
		for x in range(1, n - 1):
			var t := m.at(Vector2i(x, y))
			if t == GameMap.T.TREE or t == GameMap.T.ROCK or t == GameMap.T.WATER:
				continue
			var cnt := 0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if dx == 0 and dy == 0:
						continue
					var qt := m.at(Vector2i(x + dx, y + dy))
					if qt == GameMap.T.TREE or qt == GameMap.T.ROCK:
						cnt += 1
			if cnt >= 8:
				cnt_total += 1
	return cnt_total


func _init() -> void:
	var m := GameMap.new()
	m.generate(42, PlanetSurface.Biome.SHORE)
	print("enclosed after generate: %d" % _enclosed(m))
	var n2 := GameMap.N
	for y in range(1, n2 - 1):
		for x in range(1, n2 - 1):
			var t := m.at(Vector2i(x, y))
			if t == GameMap.T.TREE or t == GameMap.T.ROCK or t == GameMap.T.WATER:
				continue
			var cnt := 0
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if dx == 0 and dy == 0:
						continue
					var qt := m.at(Vector2i(x + dx, y + dy))
					if qt == GameMap.T.TREE or qt == GameMap.T.ROCK:
						cnt += 1
			if cnt >= 8:
				print("enclosed at %d,%d type %d" % [x, y, t])
				for yy in range(y - 2, y + 3):
					var row := ""
					for xx in range(x - 2, x + 3):
						var tt := m.at(Vector2i(xx, yy))
						row += "#" if tt == GameMap.T.ROCK else ("T" if tt == GameMap.T.TREE else ("~" if tt == GameMap.T.WATER else ("=" if tt == GameMap.T.FORD else ("r" if tt == GameMap.T.ROAD else "."))))
					print("  " + row)
	m._prune_pockets()
	print("enclosed after extra prune: %d" % _enclosed(m))
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	m._carve_passages(rng)
	print("enclosed after extra passages: %d" % _enclosed(m))
	var n := GameMap.N
	# достижимость от центра
	var seen := PackedByteArray()
	seen.resize(n * n)
	var queue: Array[Vector2i] = [Vector2i(n / 2, n / 2)]
	seen[(n / 2) * n + n / 2] = 1
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var q: Vector2i = c + off
			if q.x < 0 or q.y < 0 or q.x >= n or q.y >= n:
				continue
			var qi: int = q.y * n + q.x
			if seen[qi] == 1:
				continue
			var t := m.terrain[qi]
			if t == GameMap.T.WATER or t == GameMap.T.TREE or t == GameMap.T.ROCK:
				continue
			seen[qi] = 1
			queue.append(q)
	for g in m.gates:
		var gc := m.cell_of(g)
		print("gate %s cell %s terrain %d reachable %s" % [str(g), str(gc), m.at(gc), str(seen[gc.y * n + gc.x] == 1)])
	var prof := ""
	for x in range(0, n, 3):
		var t := m.at(Vector2i(x, 225))
		prof += "#" if t == GameMap.T.ROCK else ("~" if t == GameMap.T.WATER else ("=" if t == GameMap.T.FORD else ("r" if t == GameMap.T.ROAD else ".")))
	print("row225 x0..450 step3: " + prof)
	# кластеры препятствий без проходов
	for type in [GameMap.T.TREE, GameMap.T.ROCK]:
		var s2 := PackedByteArray()
		s2.resize(n * n)
		for i in n * n:
			if s2[i] == 1 or m.terrain[i] != type:
				continue
			var q2: Array[Vector2i] = [Vector2i(i % n, i / n)]
			s2[i] = 1
			var h2 := 0
			var size := 0
			var x0 := n
			var x1 := 0
			var y0 := n
			var y1 := 0
			while h2 < q2.size():
				var c := q2[h2]
				h2 += 1
				size += 1
				x0 = mini(x0, c.x)
				x1 = maxi(x1, c.x)
				y0 = mini(y0, c.y)
				y1 = maxi(y1, c.y)
				for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var q: Vector2i = c + off
					if q.x < 0 or q.y < 0 or q.x >= n or q.y >= n:
						continue
					var qi: int = q.y * n + q.x
					if s2[qi] == 0 and m.terrain[qi] == type:
						s2[qi] = 1
						q2.append(q)
			if size < 10:
				continue
			var clear := 0
			for row in range(y0 - 1, y1 + 2):
				var ok := true
				for x in range(x0, x1 + 1):
					if m.at(Vector2i(x, row)) == type:
						ok = false
						break
				if ok:
					clear += 1
			for col in range(x0 - 1, x1 + 2):
				var ok2 := true
				for y in range(y0, y1 + 1):
					if m.at(Vector2i(col, y)) == type:
						ok2 = false
						break
				if ok2:
					clear += 1
			var fill := size / float((x1 - x0 + 1) * (y1 - y0 + 1))
			if fill >= 0.6 and clear < 2:
				print("BAD cluster type %d size %d bbox %d,%d - %d,%d fill %.2f clear %d" % [type, size, x0, y0, x1, y1, fill, clear])
				for row in range(y0 - 2, y1 + 3):
					var line := ""
					for x in range(x0 - 2, x1 + 3):
						var t := m.at(Vector2i(x, row))
						line += "#" if t == type else ("." if t == GameMap.T.GRASS or t == GameMap.T.ROAD else "~")
					print("%3d %s" % [row, line])
	quit(0)
