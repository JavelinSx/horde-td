extends SceneTree


func _init() -> void:
	for n in [100, 1000, 10000]:
		var m := GameMap.new()
		m.generate(42)
		var sim := UnitSim.new()
		sim.map = m
		var a := Army.new()
		a.anchor = Vector2(0, 40)
		sim.add_army(a)
		sim.spawn(0, n / 2, 0)
		sim.spawn_enemies(n / 2, Vector2(0, -60), 20.0, 1)
		var t0 := Time.get_ticks_usec()
		for i in 60:
			sim.step(UnitSim.TICK)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0 / 60.0
		print("sim n=%d  %.2f ms/tick" % [sim.count(), ms])
	quit(0)
