# T3: детерминированный батч-раннер балансных боёв (headless SceneTree, НЕ игровой билд).
# Логика боя — как в quick_run.gd редактора (read-only reuse): модель -> Balance,
# seed, атака соседнего нейтрального гекса, тики всего core; метрики богаче:
# урон по типам/волнам, потери по типам, HP замка. Пишет tools/out/runs.jsonl.
# Запуск: Godot --headless --path . --script res://tools/report/run_batch.gd -- [сидов] [базовый_сид]
extends SceneTree

const Model = preload("res://tools/level_editor/model.gd")

const OUT_PATH := "res://tools/out/runs.jsonl"
const SCHEMA := 1
const MAX_T := 700.0

# Стратегии-lite: доля выделенных сил. base (таймер-спавн) — множитель воинов атаки
# (гарнизон старта = 60); волновые варианты — множитель count волн (защита фиксирована).
const STRATEGIES := [
	{"id": "eco", "war_mult": 0.5, "wave_mult": 0.75},
	{"id": "std", "war_mult": 0.75, "wave_mult": 1.0},
	{"id": "allin", "war_mult": 1.0, "wave_mult": 1.25},
]

# Расписание волн для вариантов (тип/количество/delay/ворота) — как в редакторе.
const WAVE_SCHEDULE := [
	{"type": "grunt", "count": 20, "delay": 0.5, "gate": 0},
	{"type": "archer", "count": 12, "delay": 6.0, "gate": 1},
	{"type": "cavalry", "count": 8, "delay": 12.0, "gate": 2},
	{"type": "grunt", "count": 20, "delay": 18.0, "gate": 0},
	{"type": "archer", "count": 12, "delay": 24.0, "gate": 1},
]


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var seeds_n := 6
	var base_seed := 1000
	if args.size() >= 1:
		seeds_n = clampi(int(args[0]), 1, 200)
	if args.size() >= 2:
		base_seed = int(args[1])

	var base := Model.load_all()
	var variants := _build_variants(base)
	DirAccess.make_dir_recursive_absolute("res://tools/out")
	var fa := FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if fa == null:
		printerr("не удалось открыть ", OUT_PATH, " (код ", FileAccess.get_open_error(), ")")
		quit(1)
		return

	var total := 0
	var errors := 0
	for v in variants:
		for st in STRATEGIES:
			# Волновые варианты: стратегия масштабирует count волн (сид/защита не меняются).
			var m: Dictionary = v["model"]
			if _wave_mode(m):
				m = _scaled_waves(m, float(st["wave_mult"]))
			var cfg_hash := JSON.stringify(m).sha256_text().substr(0, 12)
			for i in seeds_n:
				var rec := _run_one(m, str(v["id"]), st, base_seed + i, cfg_hash)
				if rec.has("error"):
					errors += 1
					printerr("прогон с ошибкой: ", rec)
				fa.store_string(JSON.stringify(rec) + "\n")
				total += 1
				if not rec.has("error"):
					print("variant=%s strategy=%s seed=%d win=%s time=%.1f dealt=%.0f taken=%.0f" % [
						rec["variant"], rec["strategy"], rec["seed"], str(rec["win"]),
						rec["time"], rec["dealt"]["1"], _sum_dict(rec["taken"]["1"])])
	fa.close()
	print("RUN BATCH: %d прогонов (%d ошибок) -> %s" % [total, errors, OUT_PATH])
	quit(1 if errors == total else 0)


# --- варианты конфигов (модель редактора применяется только в этом процессе) ---

static func _build_variants(base: Dictionary) -> Array:
	# Полные записи юнитов/башен: свежие .tres + оверрайды текущего units.json/towers.json.
	# Нужно, чтобы варианты не наследовали мутации .tres от предыдущих вариантов.
	var fresh := Model.diff_defaults()
	var full_units := {}
	for id: String in Model.UNIT_IDS:
		var e: Dictionary = fresh["units"][id].duplicate(true)
		var bo = base.get("units", {}).get("units", {}).get(id, {})
		if bo is Dictionary:
			for k in bo:
				e[k] = bo[k]
		full_units[id] = e
	var full_towers := {}
	for id: String in Model.TOWER_IDS:
		var e: Dictionary = fresh["towers"][id].duplicate(true)
		var bo = base.get("towers", {}).get("towers", {}).get(id, {})
		if bo is Dictionary:
			for k in bo:
				e[k] = bo[k]
		full_towers[id] = e

	var out := [{"id": "base", "model": base}]
	# waves: расписание волн вместо таймер-спавна (состав атаки = сумма волн).
	var mw := base.duplicate(true)
	mw["waves"] = {"schema_version": 1, "missions": {"default": {"mission_type": "capture", "waves": WAVE_SCHEDULE.duplicate(true)}}}
	mw["units"] = {"schema_version": 1, "sim": base.get("units", {}).get("sim", {}).duplicate(true), "units": full_units.duplicate(true)}
	mw["towers"] = {"schema_version": 1, "towers": full_towers.duplicate(true)}
	out.append({"id": "waves", "model": mw})
	# waves_def+: HP защитников-воинов ×1.3 (нейтральный гарнизон — warrior).
	var md := mw.duplicate(true)
	md["units"]["units"]["warrior"]["hp"] = float(md["units"]["units"]["warrior"]["hp"]) * 1.3
	out.append({"id": "waves_def+", "model": md})
	# waves_att-: урон атакующих типов ×0.8.
	var ma := mw.duplicate(true)
	for id: String in ["grunt", "archer", "cavalry"]:
		ma["units"]["units"][id]["dmg"] = float(ma["units"]["units"][id]["dmg"]) * 0.8
	out.append({"id": "waves_att-", "model": ma})
	return out


static func _wave_mode(m: Dictionary) -> bool:
	var wl = m.get("waves", {}).get("missions", {}).get("default", {}).get("waves", [])
	return wl is Array and not wl.is_empty()


static func _scaled_waves(m: Dictionary, mult: float) -> Dictionary:
	var out := m.duplicate(true)
	var wl: Array = out["waves"]["missions"]["default"]["waves"]
	for w in wl:
		w["count"] = maxi(1, int(round(float(w["count"]) * mult)))
	return out


# --- один прогон (паттерн quick_run.gd + расширенные метрики) ---

static func _run_one(model: Dictionary, variant_id: String, st: Dictionary, game_seed: int, cfg_hash: String) -> Dictionary:
	Model.apply_to_balance(model)
	seed(game_seed)
	var core := StrategyCore.new()
	core.new_game(0, game_seed)
	var src: Cell = core.start_cells[0]
	var dst: Cell = null
	for n in core.neighbors(src):
		if n.owner < 0 and n.biome != PlanetSurface.Biome.OCEAN:
			dst = n
			break
	if dst == null:
		return {"error": "нет нейтрального гекса рядом со стартом", "variant": variant_id, "strategy": st["id"], "seed": game_seed}
	var wave_mode := _wave_mode(model)
	# В волновых вариантах гейт воинов фиксирован (защита = max(force, гарнизон)),
	# силу атаки задают волны; в base стратегия масштабирует выделенных воинов.
	var warriors := 60 if wave_mode else clampi(int(round(60.0 * float(st["war_mult"]))), 1, 60)
	var inf := "%s_infantry" % Balance.race_of_faction(0)
	if not core.order_attack(src, dst, {inf: warriors}):
		return {"error": "order_attack отклонён", "variant": variant_id, "strategy": st["id"], "seed": game_seed}
	var b: Battle = dst.battle
	var castle0 := b.sim.castle_hp
	var init_def := _team_counts(b.sim, 0)
	var init_att: Dictionary = b.reserve.duplicate()
	var prev := _sums(b.sim)
	var prev_reserve: Dictionary = b.reserve.duplicate()

	# Бакеты урона по волнам: расписание (окно от delay до следующего delay)
	# либо батчи таймер-спавна (новый бакет на каждое событие спавна из резерва).
	var buckets: Array = []
	if wave_mode:
		for wi in b.wave_list.size():
			buckets.append(_new_bucket(wi, str(b.wave_list[wi]["type"])))
	else:
		buckets.append(_new_bucket(0, ""))
	var batch_idx := 0

	var dealt := {"0": 0.0, "1": 0.0}
	var taken := {"0": {}, "1": {}}
	var t := 0.0
	while dst.battle != null and t < MAX_T:
		core.tick(UnitSim.TICK)
		t += UnitSim.TICK
		# Спавны атакующих: дельта резерва по типам (волны и таймер одинаково).
		var spawned := {}
		var spawned_total := 0
		for tid: String in prev_reserve:
			var d := int(prev_reserve[tid]) - int(b.reserve.get(tid, 0))
			if d > 0:
				spawned[tid] = d
				spawned_total += d
		prev_reserve = b.reserve.duplicate()
		if not wave_mode and spawned_total > 0:
			batch_idx += 1
			buckets.append(_new_bucket(batch_idx, ""))
		var bi := clampi(b.wave_idx - 1, 0, buckets.size() - 1) if wave_mode else batch_idx
		var bucket: Dictionary = buckets[bi]
		bucket["spawned"] = int(bucket["spawned"]) + spawned_total

		var now := _sums(b.sim)
		# Урон по типам = сумма HP до + HP спавнов - сумма HP после (сверхурон учитывается,
		# лечения в симе нет). Кламп в 0 — как в quick_run.
		var tick_taken1 := 0.0
		var tick_taken0 := 0.0
		for tid: String in Balance.UNIT_PATHS:
			var full_hp: float = Balance.unit_defs[Battle.type_idx(tid)].hp
			var t1 := maxf(0.0, float(prev["hp1"].get(tid, 0.0)) + float(spawned.get(tid, 0)) * full_hp - float(now["hp1"].get(tid, 0.0)))
			var t0 := maxf(0.0, float(prev["hp0"].get(tid, 0.0)) - float(now["hp0"].get(tid, 0.0)))
			if t1 > 0.0:
				taken["1"][tid] = float(taken["1"].get(tid, 0.0)) + t1
				bucket["taken_by_type"][tid] = float(bucket["taken_by_type"].get(tid, 0.0)) + t1
				tick_taken1 += t1
			if t0 > 0.0:
				taken["0"][tid] = float(taken["0"].get(tid, 0.0)) + t0
				tick_taken0 += t0
		var struct_dmg := maxf(0.0, float(prev["struct"]) - float(now["struct"]))
		var castle_dmg := maxf(0.0, float(prev["castle"]) - float(now["castle"]))
		# Атакующие наносят урон юнитам защиты + структурам + замку; защита — юнитам атаки.
		var d1 := tick_taken0 + struct_dmg + castle_dmg
		dealt["1"] = float(dealt["1"]) + d1
		dealt["0"] = float(dealt["0"]) + tick_taken1
		bucket["dealt"] = float(bucket["dealt"]) + d1
		bucket["taken"] = float(bucket["taken"]) + tick_taken0 + tick_taken1
		prev = now

	var surv1 := b.survivors(1)
	var surv0 := b.survivors(0)
	var losses1 := {}
	for tid: String in init_att:
		losses1[tid] = int(init_att[tid]) - int(surv1.get(tid, 0))
	var losses0 := {}
	for tid: String in init_def:
		losses0[tid] = int(init_def[tid]) - int(surv0.get(tid, 0))
	return {
		"schema": SCHEMA,
		"variant": variant_id,
		"strategy": st["id"],
		"seed": game_seed,
		"config_hash": cfg_hash,
		"target": Model.hex_key(dst.coord),
		"win": dst.owner == 0,
		"time": b.duration,
		"waves_total": b.wave_list.size(),
		"waves_spawned": b.wave_idx if wave_mode else batch_idx + 1,
		"dealt": dealt,
		"taken": taken,
		"losses": {"0": losses0, "1": losses1},
		"castle_hp": b.sim.castle_hp,
		"castle_hp0": castle0,
		"structs_lost": b.struct_taken,
		"structs_total": b.struct_total,
		"buckets": buckets,
	}


static func _new_bucket(i: int, type: String) -> Dictionary:
	return {"i": i, "type": type, "spawned": 0, "dealt": 0.0, "taken": 0.0, "taken_by_type": {}}


# Суммы HP по командам/типам + структуры + замок (для дельт между тиками).
static func _sums(sim: UnitSim) -> Dictionary:
	var hp0 := {}
	var hp1 := {}
	for i in sim.count():
		var id: String = sim.defs()[sim.utype[i]].id
		if sim.team[i] == 0:
			hp0[id] = float(hp0.get(id, 0.0)) + sim.hp[i]
		else:
			hp1[id] = float(hp1.get(id, 0.0)) + sim.hp[i]
	var st := 0.0
	for s in sim.structures:
		st += s.hp
	return {"hp0": hp0, "hp1": hp1, "struct": st, "castle": sim.castle_hp}


static func _team_counts(sim: UnitSim, team: int) -> Dictionary:
	var out := {}
	for i in sim.count():
		if sim.team[i] == team:
			var id: String = sim.defs()[sim.utype[i]].id
			out[id] = int(out.get(id, 0)) + 1
	return out


static func _sum_dict(d: Dictionary) -> float:
	var s := 0.0
	for v in d.values():
		s += float(v)
	return s
