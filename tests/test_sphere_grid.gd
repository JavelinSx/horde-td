extends SceneTree


func _init() -> void:
	var fails := 0
	var g := SphereGrid.new(6)
	if g.count != 362:
		fails += 1
		printerr("f6 count %d != 362" % g.count)
	var pent := 0
	for i in g.count:
		if g.pentagon[i] == 1:
			pent += 1
	if pent != 12:
		fails += 1
		printerr("pentagons %d != 12" % pent)
	for i in g.count:
		var deg := g.neighbor_ids[i].size()
		if deg != 5 and deg != 6:
			fails += 1
			printerr("cell %d degree %d" % [i, deg])
		if (deg == 5) != (g.pentagon[i] == 1):
			fails += 1
			printerr("cell %d pentagon flag mismatch" % i)
		if absf(g.centers[i].length() - 1.0) > 1e-5:
			fails += 1
			printerr("cell %d center not unit" % i)
		if g.corners[i].size() != deg:
			fails += 1
			printerr("cell %d corners %d != degree %d" % [i, g.corners[i].size(), deg])
		for nid in g.neighbor_ids[i]:
			if not g.neighbor_ids[nid].has(i):
				fails += 1
				printerr("asymmetric adjacency %d -> %d" % [i, nid])
		for cv in g.corners[i]:
			if absf(cv.length() - 1.0) > 1e-5:
				fails += 1
				printerr("cell %d corner not unit" % i)
	var seen_coords: Dictionary = {}
	for c in g.coords:
		if seen_coords.has(c):
			fails += 1
			printerr("duplicate coord %s" % str(c))
		seen_coords[c] = true
	# Покрытие: любое направление сферы близко к какому-то центру клетки.
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	for k in 300:
		var dir := Vector3(rng.randf_range(-1, 1), rng.randf_range(-1, 1), rng.randf_range(-1, 1)).normalized()
		var best := g.cell_at_dir(dir)
		var ang := acos(clampf(g.centers[best].dot(dir), -1.0, 1.0))
		if ang > 0.2:
			fails += 1
			printerr("coverage hole: angle %.3f" % ang)
	# Детерминизм: две сборки идентичны.
	var g2 := SphereGrid.new(6)
	for i in g.count:
		if g.centers[i] != g2.centers[i] or g.coords[i] != g2.coords[i] or g.neighbor_ids[i] != g2.neighbor_ids[i]:
			fails += 1
			printerr("grid not deterministic at %d" % i)
			break
	var g3 := SphereGrid.new(3)
	if g3.count != 92:
		fails += 1
		printerr("f3 count %d != 92" % g3.count)
	var g1 := SphereGrid.new(1)
	if g1.count != 12:
		fails += 1
		printerr("f1 count %d != 12" % g1.count)
	for i in g1.count:
		if g1.neighbor_ids[i].size() != 5:
			fails += 1
			printerr("f1 cell %d not pentagon" % i)
	if fails == 0:
		print("SPHERE GRID TESTS OK")
	else:
		printerr("SPHERE GRID TESTS FAIL: %d" % fails)
	quit(0 if fails == 0 else 1)
