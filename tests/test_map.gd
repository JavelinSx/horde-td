extends SceneTree


func _init() -> void:
	var fails := 0
	for biome in [PlanetSurface.Biome.LAND, PlanetSurface.Biome.SHORE, PlanetSurface.Biome.RUIN]:
		for s in [1, 7, 42, 1234]:
			var m := GameMap.new()
			m.generate(s, biome)
			if m.biome != biome:
				fails += 1
				printerr("seed %d: biome not stored" % s)
			var water := 0
			var ford := 0
			var road := 0
			var trees := 0
			var rocks := 0
			for t in m.terrain:
				if t == GameMap.T.WATER:
					water += 1
				elif t == GameMap.T.FORD:
					ford += 1
				elif t == GameMap.T.ROAD:
					road += 1
				elif t == GameMap.T.TREE:
					trees += 1
				elif t == GameMap.T.ROCK:
					rocks += 1
			if biome == PlanetSurface.Biome.RUIN and rocks <= trees:
				fails += 1
				printerr("seed %d: ruin biome not rock-dominated (%d rocks, %d trees)" % [s, rocks, trees])
			if biome == PlanetSurface.Biome.SHORE and water < 200:
				fails += 1
				printerr("seed %d: shore biome too dry (%d water)" % [s, water])
			if water < 100:
				fails += 1
				printerr("seed %d: too little water %d" % [s, water])
			if ford < 4:
				fails += 1
				printerr("seed %d: too few fords %d" % [s, ford])
			if road < 200:
				fails += 1
				printerr("seed %d: too little road %d" % [s, road])
			for g in m.gates:
				if not _reachable(m, m.cell_of(g), m.cell_of(Vector2.ZERO)):
					fails += 1
					printerr("seed %d: gate %s not connected to castle" % [s, g])
			var found_water := false
			var found_road := false
			for y in GameMap.N:
				for x in GameMap.N:
					var c := Vector2i(x, y)
					var p := m.cell_center(c)
					if m.at(c) == GameMap.T.WATER:
						found_water = true
						if not m.blocked(p):
							fails += 1
							printerr("seed %d: water not blocked" % s)
					elif m.at(c) == GameMap.T.ROAD:
						found_road = true
						if m.blocked(p):
							fails += 1
							printerr("seed %d: road blocked" % s)
			if not found_water or not found_road:
				fails += 1
				printerr("seed %d: missing terrain kinds" % s)
			var h := m.height_at(Vector2(30, 30))
			if is_nan(h) or is_inf(h):
				fails += 1
				printerr("seed %d: bad height" % s)
			if not _passages_ok(m, GameMap.T.TREE) or not _passages_ok(m, GameMap.T.ROCK):
				fails += 1
				printerr("seed %d: cluster without 2+ through passages" % s)
			for y in range(1, GameMap.N - 1):
				for x in range(1, GameMap.N - 1):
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
						fails += 1
						printerr("seed %d: enclosed free cell at %d,%d" % [s, x, y])
	if fails == 0:
		print("MAP TESTS OK")
	else:
		printerr("MAP TESTS FAIL: %d" % fails)
	quit(0 if fails == 0 else 1)


func _passages_ok(m: GameMap, type: int) -> bool:
	var seen := PackedByteArray()
	seen.resize(GameMap.N * GameMap.N)
	for i in GameMap.N * GameMap.N:
		if seen[i] == 1 or m.terrain[i] != type:
			continue
		var queue: Array[Vector2i] = [Vector2i(i % GameMap.N, i / GameMap.N)]
		seen[i] = 1
		var head := 0
		var size := 0
		var x0 := GameMap.N
		var x1 := 0
		var y0 := GameMap.N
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
				if q.x < 0 or q.y < 0 or q.x >= GameMap.N or q.y >= GameMap.N:
					continue
				var qi := q.y * GameMap.N + q.x
				if seen[qi] == 0 and m.terrain[qi] == type:
					seen[qi] = 1
					queue.append(q)
		if size < 10:
			continue
		var clear_lines := 0
		for row in range(y0 - 1, y1 + 2):
			var ok := true
			for x in range(x0, x1 + 1):
				if m.at(Vector2i(x, row)) == type:
					ok = false
					break
			if ok:
				clear_lines += 1
		for col in range(x0 - 1, x1 + 2):
			var ok2 := true
			for y in range(y0, y1 + 1):
				if m.at(Vector2i(col, y)) == type:
					ok2 = false
					break
			if ok2:
				clear_lines += 1
		var fill := size / float((x1 - x0 + 1) * (y1 - y0 + 1))
		if fill >= 0.6 and clear_lines < 2:
			return false
	return true


func _reachable(m: GameMap, a: Vector2i, b: Vector2i) -> bool:
	var seen := PackedByteArray()
	seen.resize(GameMap.N * GameMap.N)
	var queue: Array[Vector2i] = [a]
	seen[a.y * GameMap.N + a.x] = 1
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		if c == b:
			return true
		for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var q: Vector2i = c + off
			if q.x < 0 or q.y < 0 or q.x >= GameMap.N or q.y >= GameMap.N:
				continue
			var qi: int = q.y * GameMap.N + q.x
			if seen[qi] == 1:
				continue
			var t := m.terrain[qi]
			if t == GameMap.T.WATER or t == GameMap.T.TREE or t == GameMap.T.ROCK:
				continue
			seen[qi] = 1
			queue.append(q)
	return false
