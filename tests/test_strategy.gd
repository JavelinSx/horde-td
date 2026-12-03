extends SceneTree


func _init() -> void:
	seed(42)
	var fails := 0
	var core := StrategyCore.new()
	core.new_game(0, 42)
	if core.cells.size() != 362:
		fails += 1
		printerr("hex count %d != 362" % core.cells.size())
	var src := core.start_cells[0]
	if src == null or src.owner != 0 or not src.has_fortress():
		fails += 1
		printerr("player start cell wrong")
	var dst: Cell = null
	for n in core.neighbors(src):
		if n.owner < 0 and n.biome != PlanetSurface.Biome.OCEAN:
			dst = n
			break
	if dst == null or dst.owner != -1:
		fails += 1
		printerr("target cell not neutral")
	var g0 := src.garrison_total()
	# Стартовый гарнизон теперь пехота расы игрока (ростер), не legacy warrior.
	var inf0 := "%s_infantry" % Balance.race_of_faction(0)
	if not core.order_attack(src, dst, {inf0: g0}):
		fails += 1
		printerr("order_attack rejected")
	if src.garrison_total() != 0:
		fails += 1
		printerr("reserves not deducted by count")
	if dst.battle == null or dst.battle.mode != Battle.Mode.FULL:
		fails += 1
		printerr("player battle not full")
	var t := 0.0
	while dst.battle != null and t < 240.0:
		core.tick(UnitSim.TICK)
		t += UnitSim.TICK
	if dst.battle != null:
		fails += 1
		printerr("battle did not finish in 240s")
	else:
		if dst.owner != 0:
			fails += 1
			printerr("equal-power neutral capture failed (owner %d)" % dst.owner)
		for s in dst.structures:
			if s.owner != 0 or s.hp > s.max_hp * 0.5 + 0.01:
				fails += 1
				printerr("captured structures not flipped/ruined")
	var abstract_seen := false
	for i in 7200:
		core.tick(UnitSim.TICK)
		for b in core.battles:
			if b.mode == Battle.Mode.ABSTRACT:
				abstract_seen = true
	if not abstract_seen:
		fails += 1
		printerr("no abstract battles at map scale")
	var owned := 0
	for c in core.cells:
		if c.owner >= 0:
			owned += 1
	if owned < 8:
		fails += 1
		printerr("no expansion: owned %d" % owned)
	var pc := core.start_cells[0]
	var g := pc.garrison_total()
	var pb := Battle.new()
	pb.setup_peace(pc, Color(0.3, 0.6, 0.25))
	for i in 100:
		pb.step(UnitSim.TICK)
	if pb.phase != Battle.Phase.RUNNING or pb.sim.team_counts[1] != 0 or pb.sim.team_counts[0] != g:
		fails += 1
		printerr("peace view broken")
	if core.factions[0].color != Color("4DFF88"):
		fails += 1
		printerr("player race not green")
	var nc := core.center
	var nb := Battle.new()
	nb.setup_peace(nc, Color(0.55, 0.55, 0.6))
	if nb.sim.team_counts[0] != nc.standing_garrison() or nc.standing_garrison() < 10:
		fails += 1
		printerr("neutral standing groups missing")
	if nc.resource_pos.is_empty() or nc.outpost_pos.is_empty():
		fails += 1
		printerr("resource/outpost layout not generated")
	var guarded := 0
	for op in nc.outpost_pos:
		for rp in nc.resource_pos:
			if op.distance_to(rp) < 0.01:
				guarded += 1
	if guarded < mini(nc.outpost_pos.size(), nc.resource_pos.size()):
		fails += 1
		printerr("outposts not tied to resources")

	var core2 := StrategyCore.new()
	core2.new_game(0, 7)
	core2.factions[0].gold = 5000
	core2.factions[0].ores[core2.factions[0].res_focus] = 500
	var bc := core2.start_cells[0]
	if not core2.build(bc, 0, "barracks"):
		fails += 1
		printerr("build barracks rejected")
	for i in 400:
		core2.tick(UnitSim.TICK)
	var bar := bc.structures[0].find_building("barracks")
	if bar == null or not bar.ready():
		fails += 1
		printerr("barracks not completed")
	var g_before := bc.garrison_total()
	if not core2.hire(bc, "warrior", 5):
		fails += 1
		printerr("hire rejected")
	for i in 400:
		core2.tick(UnitSim.TICK)
	if bc.garrison_total() < g_before + 5:
		fails += 1
		printerr("hire queue not delivered")
	if not core2.build(bc, 0, "walls"):
		fails += 1
		printerr("walls rejected")
	var hp_before := bc.structures[0].max_hp
	for i in 400:
		core2.tick(UnitSim.TICK)
	if bc.structures[0].max_hp <= hp_before:
		fails += 1
		printerr("walls hp bonus missing")
	if not core2.upgrade(bc, 0, "barracks"):
		fails += 1
		printerr("upgrade rejected")
	if bc.structures[0].find_building("barracks").level != 2:
		fails += 1
		printerr("upgrade level wrong")

	var gv = load("res://scripts/strategy/game.gd").new()
	get_root().add_child(gv)
	gv._ready()
	var vc: Cell = gv.core.start_cells[0]
	gv.view_cell(vc)
	var pv: Battle = gv.viewed_battle
	pv.sim.armies[0].anchor = Vector2(30, 30)
	gv.to_overworld()
	gv.view_cell(vc)
	if gv.viewed_battle == null or gv.viewed_battle.sim.armies[0].anchor != Vector2(30, 30):
		fails += 1
		printerr("cell army positions not persisted across visits")
	gv.to_overworld()
	gv.queue_free()

	var dc := StrategyCore.new()
	dc.new_game(0, 3)
	if not dc.propose_alliance(0, 1):
		fails += 1
		printerr("alliance proposal rejected at equal strength")
	if dc.factions[0].relation_to(1) != "ally":
		fails += 1
		printerr("alliance not set")
	dc._declare_war(0, 2)
	if not dc.propose_peace(0, 2):
		fails += 1
		printerr("peace proposal rejected")
	var tsrc := dc.start_cells[0]
	var tdst := dc.neighbors(tsrc)[0]
	tdst.owner = 0
	tdst.garrison = {}
	if not dc.transfer(tsrc, tdst, {inf0: 10}):
		fails += 1
		printerr("transfer rejected")
	for i in 200:
		dc.tick(UnitSim.TICK)
	if int(tdst.garrison.get(inf0, 0)) != 10:
		fails += 1
		printerr("transfer not delivered")
	var far := dc.center
	if dc.info_visible(far):
		fails += 1
		printerr("far cell visible without scout")
	dc.factions[0].gold = 100
	if not dc.scout(far) or not dc.info_visible(far):
		fails += 1
		printerr("scout failed")
	var rc := StrategyCore.new()
	rc.new_game(0, 1, 3)
	if rc.cells.size() != 92:
		fails += 1
		printerr("freq 3 cells %d != 92" % rc.cells.size())

	seed(7)
	var simD := UnitSim.new()
	var stD := SimStructure.new()
	var csD := CellStructure.new(CellStructure.Kind.FORTRESS, 0)
	csD.buildings.append(Building.new(preload("res://data/buildings/walls.tres"), 0.0))
	stD.cell_struct = csD
	stD.hp = 1000.0
	stD.last_hp = 1000.0
	stD.max_hp = 1000.0
	simD.structures.append(stD)
	for k in 300:
		stD.hp -= 2.0
		simD._siege_damage(stD, 2.0)
	if not csD.buildings.is_empty():
		fails += 1
		printerr("siege never destroyed building")
	var simK := UnitSim.new()
	var mK := GameMap.new()
	mK.generate(9)
	simK.map = mK
	var stK := SimStructure.new()
	stK.hp = 200.0
	stK.max_hp = 200.0
	stK.last_hp = 200.0
	stK.radius = 8.0
	simK.structures.append(stK)
	simK.spawn_enemies(3, Vector2(0, -18), 1.0, 9)
	for i in 600:
		simK.step(UnitSim.TICK)
	if stK.hp >= 200.0:
		fails += 1
		printerr("catapult did not damage structure")
	var core4 := StrategyCore.new()
	core4.new_game(0, 5)
	var pc4 := core4.start_cells[0]
	var b4 := Battle.new()
	b4.setup(pc4, 1, {"warrior": 40}, true)
	pc4.battle = b4
	core4.battles.append(b4)
	if not core4.retreat(pc4):
		fails += 1
		printerr("retreat rejected")
	for i in 10:
		core4.tick(UnitSim.TICK)
	if pc4.owner != 1:
		fails += 1
		printerr("retreat did not cede cell")
	var nb4 := core4.neighbors(pc4)[0]
	if nb4.owner == 0 and int(nb4.garrison.get("warrior", 0)) < 1:
		fails += 1
		printerr("retreat survivors not saved")
	for c in core4.cells:
		if c.owner == 0:
			c.owner = 1
	core4.tick(UnitSim.TICK)
	if not core4.defeat or not core4.factions[0].eliminated:
		fails += 1
		printerr("elimination/defeat not triggered")

	var bp := StrategyCore.new()
	bp.new_game(0, 42)
	var bp2 := StrategyCore.new()
	bp2.new_game(0, 999)
	var probe := Vector3(0.3, 0.5, 0.8).normalized()
	if bp.planet.noise_at_dir(probe) == bp2.planet.noise_at_dir(probe):
		fails += 1
		printerr("planet does not vary with game seed")
	var ocean_cells: Array[Cell] = []
	for c in bp.cells:
		if c.biome == PlanetSurface.Biome.LAND or c.biome == PlanetSurface.Biome.RUIN:
			if bp.planet.biome_at_dir(bp.grid.centers[c.id]) != c.biome:
				fails += 1
				printerr("biome mismatch with planet surface")
		if c.biome == PlanetSurface.Biome.OCEAN:
			ocean_cells.append(c)
			if not c.structures.is_empty() or c.garrison_total() != 0 or c.owner != -1 or c.income != 0.0:
				fails += 1
				printerr("ocean cell inhabited")
	for st in bp.start_cells + [bp.center]:
		if st.biome == PlanetSurface.Biome.OCEAN:
			fails += 1
			printerr("start/center cell is ocean")
	var seen_o: Dictionary = {}
	for c in ocean_cells:
		if seen_o.has(c.id):
			continue
		var queue: Array[Cell] = [c]
		seen_o[c.id] = true
		var head := 0
		var size := 0
		while head < queue.size():
			var cur := queue[head]
			head += 1
			size += 1
			for n in bp.neighbors(cur):
				if n.biome == PlanetSurface.Biome.OCEAN and not seen_o.has(n.id):
					seen_o[n.id] = true
					queue.append(n)
		if size > PlanetSurface.MAX_OCEAN_CLUSTER:
			fails += 1
			printerr("ocean cluster too big: %d" % size)
	var seen_l: Dictionary = {}
	var lstart := bp.start_cells[0]
	var queue2: Array[Cell] = [lstart]
	seen_l[lstart.id] = true
	var head2 := 0
	while head2 < queue2.size():
		var cur := queue2[head2]
		head2 += 1
		for n in bp.neighbors(cur):
			if n.biome != PlanetSurface.Biome.OCEAN and not seen_l.has(n.id):
				seen_l[n.id] = true
				queue2.append(n)
	for c in bp.cells:
		if c.biome != PlanetSurface.Biome.OCEAN and not seen_l.has(c.id):
			fails += 1
			printerr("land cell isolated by ocean")
	if not ocean_cells.is_empty():
		var o := ocean_cells[0]
		if not bp.info_visible(o):
			fails += 1
			printerr("ocean cell not visible")
		var n0 := bp.neighbors(o)[0]
		n0.owner = 0
		n0.garrison = {"warrior": 10}
		if bp.order_attack(n0, o, {"warrior": 5}):
			fails += 1
			printerr("attack on ocean accepted")

	if fails == 0:
		print("STRATEGY TESTS OK")
	else:
		printerr("STRATEGY TESTS FAIL: %d" % fails)
	quit(0 if fails == 0 else 1)
