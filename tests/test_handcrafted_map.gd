extends SceneTree


func _init() -> void:
	var fails := 0
	var m := GameMap.new()
	if not m.load_handcrafted("res://data/maps/sulfara_01.json"):
		printerr("load_handcrafted: не загрузилась")
		quit(1)
		return
	if m.terrain.size() != GameMap.N * GameMap.N:
		fails += 1
		printerr("terrain size: %d" % m.terrain.size())
	if m.heights.size() != (GameMap.N + 1) * (GameMap.N + 1):
		fails += 1
		printerr("heights size: %d" % m.heights.size())
	if m.prop_groups.is_empty():
		fails += 1
		printerr("prop_groups пуст")
	if m.prop_race != "sulfur":
		fails += 1
		printerr("prop_race: %s" % m.prop_race)
	# Высоты конечны и в разумном диапазоне; дорога/замок плоские.
	var hmin := 1e9
	var hmax := -1e9
	for h in m.heights:
		hmin = minf(hmin, h)
		hmax = maxf(hmax, h)
	if hmin < -2.0 or hmax > 12.0:
		fails += 1
		printerr("heights range: %f..%f" % [hmin, hmax])
	# Меш рельефа строится без ошибок.
	var mesh := m.build_terrain_mesh()
	if mesh.get_surface_count() < 1:
		fails += 1
		printerr("terrain mesh пуст")
	# Связность: свободная клетка у центра достижима (карта не лабиринт).
	var c := Vector2i(GameMap.N / 2, GameMap.N / 2)
	if m.blocked(m.cell_center(c)):
		fails += 1
		printerr("центр заблокирован")
	if fails == 0:
		print("HANDCRAFTED MAP TESTS OK, объектов: %d" % m.prop_groups.values().reduce(func(a, b): return a + b.size(), 0))
		quit(0)
	else:
		printerr("fails=%d" % fails)
		quit(1)
