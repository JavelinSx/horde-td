extends SceneTree


# Расовый ростер: данные Balance, найм через производство, сим и кубы-плейсхолдеры.
func _init() -> void:
	await process_frame
	var fails := 0
	Balance.ensure_loaded()
	if Balance.UNIT_PATHS.size() != 26:
		fails += 1
		printerr("unit paths: %d != 26" % Balance.UNIT_PATHS.size())
	if Balance.building_defs.size() != 21:
		fails += 1
		printerr("building defs: %d != 21" % Balance.building_defs.size())
	var expect := {"iron": 0, "hydrogen": 1, "oxygen": 2, "sulfur": 3}
	for r in expect:
		if Balance.race_of_faction(expect[r]) != r:
			fails += 1
			printerr("race_of_faction mismatch: %s" % r)
		var u: Dictionary = Balance.roster[r]["units"]
		if u.size() != 4:
			fails += 1
			printerr("race %s roles: %d != 4" % [r, u.size()])
		for role in u:
			var d := StrategyCore.unit_def(u[role])
			if d == null or d.race != r or d.role != role:
				fails += 1
				printerr("roster def bad: %s/%s" % [r, role])
			elif Battle.type_idx(d.id) < 10:
				fails += 1
				printerr("roster idx legacy range: %s" % d.id)
		for kind in ["production", "defense"]:
			var b := StrategyCore.build_def("%s_%s" % [r, kind])
			if b == null or b.race_limit != expect[r]:
				fails += 1
				printerr("race building bad: %s_%s" % [r, kind])

	# Найм расовых юнитов: только через готовое производство своей расы.
	var core := StrategyCore.new()
	core.new_game(0, 7)
	var c: Cell = null
	for cc in core.cells:
		if cc.owner == 0:
			c = cc
			break
	if c == null:
		fails += 1
		printerr("no player cell")
	else:
		var f := core.factions[0]
		f.gold = 10000.0
		f.ores[f.focus] = 1000.0
		if core.hire(c, "iron_infantry", 5):
			fails += 1
			printerr("hire without production allowed")
		if not core.build(c, 0, "iron_production"):
			fails += 1
			printerr("build iron_production failed")
		else:
			c.structures[0].buildings[0].build_left = 0.0
			if not core.hire(c, "iron_infantry", 5):
				fails += 1
				printerr("hire with production denied")
			if core.hire(c, "oxygen_infantry", 5):
				fails += 1
				printerr("foreign race hire allowed")

	# Живая игра: старты ростера и ИИ, ведущий фракцию через производство расы.
	var core2 := StrategyCore.new()
	core2.new_game(0, 11)
	core2.autopilot = true
	var g0: Dictionary = core2.start_cells[0].garrison
	if not g0.has("iron_infantry"):
		fails += 1
		printerr("start garrison not roster: %s" % str(g0.keys()))
	for i in 3600:
		core2.tick(UnitSim.TICK)
	var f0 := core2.factions[0]
	var has_prod := false
	var roster_hired := false
	for cc2 in core2.cells:
		if cc2.owner != 0:
			continue
		for st in cc2.structures:
			if st.find_building("iron_production") != null:
				has_prod = true
		for tid in cc2.garrison:
			if str(tid).begins_with("iron_"):
				roster_hired = true
	if not has_prod:
		fails += 1
		printerr("AI never built race production")
	if not roster_hired:
		fails += 1
		printerr("AI never hired roster units")

	# Сим: расовые юниты живут и тикаются вместе с базой.
	var sim := UnitSim.new()
	var a := Army.new()
	a.anchor = Vector2(0, 8)
	var aid := sim.add_army(a)
	sim.spawn(aid, 12, Battle.type_idx("iron_tank"))
	sim.spawn(aid, 6, 0)
	sim.spawn_enemies(12, Vector2(30, 30), 4.0, Battle.type_idx("oxygen_assault"))
	for i in 120:
		sim.step(UnitSim.TICK)
	if sim.count() <= 0:
		fails += 1
		printerr("roster sim died entirely")

	# Рендер: юниты ростера — фигурки в бакете текущей стадии, кубы только зданий.
	var rend := HordeRenderer.new()
	root.add_child(rend)
	rend.sim = sim
	await process_frame
	rend.sync(0.0)
	if rend.bucket_counts[0] + rend.bucket_counts[1] + rend.bucket_counts[2] < 1:
		fails += 1
		printerr("no roster figures drawn")
	var cs := CellStructure.new()
	cs.buildings.append(Building.new(StrategyCore.build_def("iron_production"), 0.0))
	var st := SimStructure.new()
	st.cell_struct = cs
	st.pos = Vector2.ZERO
	st.team = 0
	sim.structures.append(st)
	rend.sync(0.0)
	if rend._bld.multimesh.instance_count != 1:
		fails += 1
		printerr("building cubes: %d != 1" % rend._bld.multimesh.instance_count)
	if fails == 0:
		print("ROSTER TESTS PASS")
	quit(1 if fails > 0 else 0)
