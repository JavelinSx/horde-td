extends SceneTree


func _init() -> void:
	var combos := [
		["base", false, false, false, false],
		["no_sep", true, false, false, false],
		["no_combat", false, true, false, false],
		["no_slide", false, false, true, false],
		["no_grid", false, false, false, true],
		["floor", true, true, true, true],
	]
	for c in combos:
		var m := GameMap.new()
		m.generate(42)
		var sim := UnitSim.new()
		sim.map = m
		sim._dbg_no_sep = c[1]
		sim._dbg_no_combat = c[2]
		sim._dbg_no_slide = c[3]
		sim._dbg_no_grid = c[4]
		var a := Army.new()
		a.anchor = Vector2(0, 40)
		sim.add_army(a)
		sim.spawn(0, 5000, 0)
		sim.spawn_enemies(5000, Vector2(0, -60), 20.0, 1)
		var t0 := Time.get_ticks_usec()
		for i in 60:
			sim.step(UnitSim.TICK)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0 / 60.0
		print("%s  %.2f ms/tick" % [c[0], ms])
	quit(0)