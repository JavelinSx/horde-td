# T4 автобот: headless-партии за игрока на скорости x2 (два фикс-тика за шаг),
# политика — зеркало ИИ фракций (core.autopilot). Пишет tools/out/bot_log.jsonl
# (ключевые события) и tools/out/bot_runs.jsonl (сводка партии, схема runs.jsonl-совместимая).
# Запуск: Godot --headless --path . --script res://tools/bot/run_bot.gd -- [партий] [базовый_сид] [скорость]
# скорость = фикс-тиков за шаг (2 = x2 прежнее поведение; 4/8 — быстрые балансные прогоны).
extends SceneTree

const OUT_DIR := "res://tools/out"
const TIME_CAP := 900.0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var games := int(args[0]) if args.size() > 0 else 6
	var base := int(args[1]) if args.size() > 1 else 1000
	var speed := clampi(int(args[2]) if args.size() > 2 else 2, 1, 16)
	# -1 = чередовать расы по партиям (балансный прогон), иначе фиксированная раса.
	var race_arg := clampi(int(args[3]) if args.size() > 3 else 0, -1, 3)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	var log_f := FileAccess.open(OUT_DIR + "/bot_log.jsonl", FileAccess.WRITE)
	var runs_f := FileAccess.open(OUT_DIR + "/bot_runs.jsonl", FileAccess.WRITE)
	for g in games:
		var seed := base + g
		var race := race_arg if race_arg >= 0 else g % 4
		var summary := _play(seed, log_f, speed, race)
		runs_f.store_line(JSON.stringify(summary))
		print("bot game seed %d: win %s time %.1f owned %d dealt %.0f taken %.0f losses %d" % [seed, str(summary["win"]), summary["time"], summary["owned_final"], summary["dealt"], summary["taken"], summary["losses"]])
	log_f.close()
	runs_f.close()
	print("BOT BATCH DONE: %d games -> tools/out/bot_log.jsonl, bot_runs.jsonl" % games)
	quit(0)


func _play(seed: int, log_f: FileAccess, speed: int, race: int) -> Dictionary:
	var core := StrategyCore.new()
	core.new_game(race, seed)
	core.autopilot = true
	var n := core.cells.size()
	var prev_owner := PackedInt32Array()
	prev_owner.resize(n)
	for i in n:
		prev_owner[i] = core.cells[i].owner
	var prev_phase: Dictionary = {}
	var prev_hp: Dictionary = {}
	var prev_counts: Dictionary = {}
	var seen_events: Dictionary = {}
	var dealt := 0.0
	var taken := 0.0
	var losses := 0
	var next_econ := 10.0
	var events := 0
	while core.time < TIME_CAP and not core.victory and not core.defeat:
		# xN: speed фиксированных тиков за шаг воспроизведения.
		for _s in speed:
			core.tick(UnitSim.TICK)
		for e in core.events:
			if seen_events.has(e):
				continue
			seen_events[e] = true
			events += 1
			log_f.store_line(JSON.stringify({"seed": seed, "t": core.time, "kind": "event", "text": e}))
		for i in n:
			var o := core.cells[i].owner
			if o != prev_owner[i]:
				log_f.store_line(JSON.stringify({"seed": seed, "t": core.time, "kind": "capture", "cell": i, "from": prev_owner[i], "to": o}))
				prev_owner[i] = o
		for b in core.battles:
			var ph: int = b.phase
			if not prev_phase.has(b.cell_id):
				prev_phase[b.cell_id] = ph
				prev_hp[b.cell_id] = _hp_sums(b)
				prev_counts[b.cell_id] = [b.sim.team_counts[0], b.sim.team_counts[1]]
				log_f.store_line(JSON.stringify({"seed": seed, "t": core.time, "kind": "battle_start", "cell": b.cell_id, "att": b.attacker, "def": b.defender, "mode": b.mode}))
			elif ph != prev_phase[b.cell_id]:
				prev_phase[b.cell_id] = ph
				log_f.store_line(JSON.stringify({"seed": seed, "t": core.time, "kind": "battle_end", "cell": b.cell_id, "phase": ph, "duration": b.duration}))
			if b.mode == Battle.Mode.FULL and b.sim.count() > 0:
				var hp := _hp_sums(b)
				var old: Array = prev_hp[b.cell_id]
				dealt += maxf(0.0, old[1] - hp[1])
				taken += maxf(0.0, old[0] - hp[0])
				prev_hp[b.cell_id] = hp
				var c0: int = b.sim.team_counts[0]
				var c1: int = b.sim.team_counts[1]
				var oc: Array = prev_counts[b.cell_id]
				losses += maxi(0, int(oc[0]) - c0) + maxi(0, int(oc[1]) - c1)
				prev_counts[b.cell_id] = [c0, c1]
		if core.time >= next_econ:
			next_econ += 10.0
			var f := core.factions[race]
			var owned := 0
			var gar := 0
			for c in core.cells:
				if c.owner == race:
					owned += 1
					gar += c.garrison_total()
			log_f.store_line(JSON.stringify({"seed": seed, "t": core.time, "kind": "econ", "gold": f.gold, "ore": f.ores.values(), "owned": owned, "garrison": gar}))
	var owned_final := 0
	for c in core.cells:
		if c.owner == race:
			owned_final += 1
	return {
		"seed": seed,
		"variant": "bot",
		"strategy": "mirror",
		"speed": speed,
		"race": race,
		"config_hash": "",
		"win": core.victory,
		"time": core.time,
		"dealt": dealt,
		"taken": taken,
		"losses": losses,
		"owned_final": owned_final,
		"events": events,
	}


func _hp_sums(b: Battle) -> Array:
	var s0 := 0.0
	var s1 := 0.0
	for i in b.sim.count():
		if b.sim.team[i] == 0:
			s0 += b.sim.hp[i]
		else:
			s1 += b.sim.hp[i]
	return [s0, s1]
