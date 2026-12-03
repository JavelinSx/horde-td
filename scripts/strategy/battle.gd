# Бой за клетку: полный режим (UnitSim + GameMap) или абстрактный (истощение по формулам).
# Создаётся StrategyCore; просматриваемый бой тикается из Game, фоновые — ускоренно из core.tick.
# Также используется для мирного осмотра клетки (peace) без атакующих.
class_name Battle
extends RefCounted

enum Phase { RUNNING, ATTACKER_WON, DEFENDER_WON }
enum Mode { FULL, ABSTRACT }

var cell_id: int = -1
var attacker: int = -1
var defender: int = -1
var sim := UnitSim.new()
var map := GameMap.new()
var cs_list: Array[CellStructure] = []
var towers_ref: Array[SimTower] = []
var res_pos: Array[Vector2] = []
var res_types: Array[String] = []
var out_pos: Array[Vector2] = []
var map_ready: bool = false
var layout_cell: Cell
var map_seed: int = 0
var hex_cfg: Dictionary = {}
var biome: int = PlanetSurface.Biome.LAND
var reserve: Dictionary = {}
var spawn_timer: float = 2.0
# Волны из waves.json (миссия default): непустой список -> спавн по расписанию
# delay/gate вместо таймера; пустой -> прежнее поведение (таймер, дефолты).
var wave_list: Array = []
var wave_idx: int = 0
var phase: int = Phase.RUNNING
var viewed: bool = false
var duration: float = 0.0
var mode: int = Mode.FULL
var peace: bool = false
var att_power: float = 0.0
var def_power: float = 0.0
var def_power0: float = 1.0
var struct_total: int = 0
var struct_taken: int = 0


# Строковый id типа юнита -> индекс в Balance.unit_defs (база + расовый ростер).
static func type_idx(id: String) -> int:
	Balance.ensure_loaded()
	return maxi(Balance.UNIT_PATHS.find(id), 0)


static func counts_total(c: Dictionary) -> int:
	var s := 0
	for v in c.values():
		s += int(v)
	return s


# Подготовка боя: гарнизон защитника переезжает в симуляцию; нейтралы получают
# защитников не меньше атакующей силы; силы сторон фиксируются для абстрактного режима.
func setup(target: Cell, attacker_faction: int, counts: Dictionary, full: bool, def_color: Color = UiTheme.DEAD, att_color: Color = UiTheme.MAGENTA) -> void:
	cell_id = target.id
	attacker = attacker_faction
	defender = target.owner
	map_seed = target.map_seed
	biome = target.biome
	hex_cfg = Balance.cell_cfg(target.coord)
	cs_list = target.structures
	towers_ref = target.towers
	struct_total = cs_list.size()
	sim.team_colors = [def_color, att_color]
	var force := counts_total(counts)
	var def_counts: Dictionary
	if target.owner < 0:
		def_counts = {"warrior": maxi(force, target.standing_garrison())}
	else:
		def_counts = target.garrison.duplicate()
		target.garrison = {}
	att_power = float(force)
	def_power = float(counts_total(def_counts))
	for cs in cs_list:
		def_power += cs.hp * 0.02
	def_power0 = def_power
	layout_cell = target
	if full:
		_build_sim(def_counts, counts)
	else:
		mode = Mode.ABSTRACT


# Мирный осмотр клетки: только гарнизон владельца, без атакующих и условий победы.
func setup_peace(target: Cell, def_color: Color = UiTheme.DEAD) -> void:
	peace = true
	cell_id = target.id
	defender = target.owner
	attacker = -1
	map_seed = target.map_seed
	biome = target.biome
	hex_cfg = Balance.cell_cfg(target.coord)
	cs_list = target.structures
	towers_ref = target.towers
	struct_total = cs_list.size()
	sim.team_colors = [def_color, UiTheme.MAGENTA]
	layout_cell = target
	var def_counts: Dictionary = target.garrison.duplicate() if target.owner >= 0 else {"warrior": target.standing_garrison()}
	_build_sim(def_counts, {})


# Готовая карта по dev-флагу --map=<name> (data/maps/<name>.json), иначе процедурная.
func _ensure_map() -> void:
	if map_ready:
		return
	var mname := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--map="):
			mname = a.substr(6)
	if mname != "" and map.load_handcrafted("res://data/maps/%s.json" % mname):
		map_ready = true
		return
	map.generate(map_seed, biome, hex_cfg)
	map_ready = true


# Позиции ресурсов/аванпостов генерируются один раз и кэшируются в клетке —
# повторные заходы на ту же карту видят ту же расстановку.
func _ensure_layout(target: Cell) -> void:
	if not target.resource_pos.is_empty():
		res_pos = target.resource_pos
		res_types = target.resource_types
		out_pos = target.outpost_pos
		return
	_ensure_map()
	# Позиции ресурсов: оверрайд гекса из resources.json, иначе прежняя случайная расстановка.
	var rcfg := Balance.resource_cfg(target.coord)
	var fixed: Array = rcfg.get("resources", [])
	if not fixed.is_empty():
		for r in fixed:
			var pp = r.get("pos", [0.0, 0.0])
			res_pos.append(map.free_pos(Vector2(float(pp[0]), float(pp[1]))))
			res_types.append(str(r.get("type", "сплавы")))
	else:
		for t in target.resource_types:
			var p := Vector2.ZERO
			for try in 80:
				var q := Vector2(randf_range(-120, 120), randf_range(-120, 120))
				if map.blocked(q) or q.length() < 14.0:
					continue
				var ok := true
				for e in res_pos:
					if e.distance_to(q) < 25.0:
						ok = false
						break
				if ok:
					p = q
					break
			res_pos.append(map.free_pos(p))
			res_types.append(t)
	var oi := 0
	for cs in target.structures:
		if cs.kind == CellStructure.Kind.FORTRESS:
			continue
		if oi < res_pos.size():
			out_pos.append(res_pos[oi])
		else:
			out_pos.append(map.free_pos(Vector2(randf_range(-60, 60), randf_range(-60, 60))))
		oi += 1
	target.resource_pos = res_pos
	target.resource_types = res_types
	target.outpost_pos = out_pos


# Полная симуляция: защитники распределяются по структурам, атакующие уходят в резерв (волны).
func _build_sim(def_counts: Dictionary, att_counts: Dictionary) -> void:
	mode = Mode.FULL
	# Карта и расстановка нужны только полной симуляции: абстрактные фоновые бои
	# не должны генерировать 450x450 (это секунды CPU на каждый приказ ИИ).
	_ensure_layout(layout_cell)
	_ensure_map()
	sim.map = map
	sim.invalidate_fields()
	sim.towers = towers_ref
	sim.structures.clear()
	sim.invalidate_struct_fields()
	var outpost_idx := 0
	for cs in cs_list:
		var st := SimStructure.new()
		st.kind = cs.kind
		st.max_hp = cs.max_hp
		st.hp = cs.hp
		st.team = 0
		st.radius = 8.0 if cs.kind == CellStructure.Kind.FORTRESS else 5.0
		st.cell_struct = cs
		st.last_hp = cs.hp
		if cs.kind == CellStructure.Kind.FORTRESS:
			st.pos = Vector2.ZERO
		else:
			st.pos = out_pos[outpost_idx] if outpost_idx < out_pos.size() else Vector2.ZERO
			outpost_idx += 1
		sim.structures.append(st)
	var total := counts_total(def_counts)
	# Game — autoload-идентификатор: headless --script компилирует цепочку теста
	# до регистрации autoload, поэтому узел ищем в рантайме (в тестах его нет → 0).
	var stress_n := 0
	var ml := Engine.get_main_loop()
	if ml is SceneTree:
		var g := (ml as SceneTree).root.get_node_or_null(^"Game")
		if g != null:
			stress_n = int(g.get("stress_models"))
	if stress_n > 0:
		# Стресс-пролёт: весь гарнизон одним плотным диском, иначе юниты
		# размазаны по аванпостам и формациям и ближний бакет LOD не набирается.
		var sa := Army.new()
		sa.anchor = map.free_pos(Vector2(0, 20))
		sa.color = sim.team_colors[0]
		var sid := sim.add_army(sa)
		sim.spawn(sid, total, type_idx(def_counts.keys()[0]))
		# Packed-массивы в GDScript — value-типы: пишем в локальные и присваиваем.
		var pp := sim.pos
		var qq := sim.prev_pos
		for k in total:
			var r := 6.0 * sqrt(float(k) / float(total))
			var ang := float(k) * 2.39996323
			var p := sa.anchor + Vector2(cos(ang), sin(ang)) * r
			pp[k] = p
			qq[k] = p
		sim.pos = pp
		sim.prev_pos = qq
	else:
		var per_struct := maxi(1, total / maxi(1, struct_total))
		var left := total
		for si in sim.structures.size():
			var budget := mini(per_struct, left) if si < sim.structures.size() - 1 else left
			left -= budget
			for tid in def_counts:
				var share := mini(int(def_counts[tid]), budget)
				budget -= share
				if share <= 0:
					continue
				var a := Army.new()
				a.anchor = map.free_pos(sim.structures[si].pos + Vector2(0, 8))
				a.color = sim.team_colors[0]
				var id := sim.add_army(a)
				sim.spawn(id, share, type_idx(tid))
	reserve = att_counts.duplicate()
	# Волны из конфига (мирный осмотр не трогаем): состав атаки = сумма волн.
	wave_list = [] if peace else Balance.waves.get("missions", {}).get("default", {}).get("waves", [])
	wave_idx = 0
	if not wave_list.is_empty():
		reserve = {}
		for w in wave_list:
			var tid: String = w["type"]
			reserve[tid] = int(reserve.get(tid, 0)) + int(w["count"])
		att_power = float(counts_total(reserve))


# Абстрактный бой -> полный: оставшиеся силы сторон превращаются в юнитов,
# HP структур масштабируются пропорционально оставшейся силе обороны.
func materialize() -> void:
	if mode == Mode.FULL:
		return
	var def_now := int(maxf(0.0, def_power))
	var att_now := int(maxf(0.0, att_power))
	for cs in cs_list:
		cs.hp = cs.max_hp * clampf(def_power / def_power0, 0.1, 1.0)
	# Абстрактные остатки материализуются пехотой расы стороны (legacy warrior fallback).
	var dr := Balance.race_of_faction(defender)
	var ar := Balance.race_of_faction(attacker)
	var did := "%s_infantry" % dr if dr != "" else "warrior"
	var aid := "%s_infantry" % ar if ar != "" else "warrior"
	_build_sim({did: def_now}, {aid: att_now})


# Досинхронизация симуляции с гарнизоном клетки после внешних изменений (найм/переводы).
func sync_garrison(c: Cell) -> void:
	var have := survivors(0)
	for tid in c.garrison:
		var delta := int(c.garrison[tid]) - int(have.get(tid, 0))
		if delta > 0:
			if sim.armies.is_empty():
				var a := Army.new()
				a.anchor = map.free_pos(Vector2(0, 26))
				a.color = sim.team_colors[0]
				sim.add_army(a)
			sim.spawn(sim.armies[0].id, delta, type_idx(tid))
		elif delta < 0:
			sim.remove_type(type_idx(tid), -delta)
	for tid in have:
		if not c.garrison.has(tid):
			sim.remove_type(type_idx(tid), int(have[tid]))


# Выжившие юниты команды по типам — идут в гарнизон клетки после боя/отступления.
func survivors(t: int) -> Dictionary:
	var out: Dictionary = {}
	for i in sim.count():
		if sim.team[i] == t:
			var id: String = sim.defs()[sim.utype[i]].id
			out[id] = out.get(id, 0) + 1
	return out


func reserve_total() -> int:
	return counts_total(reserve)


# Шаг боя: абстрактный — взаимное истощение; полный — волны из резерва через ворота,
# победа по захвату всех структур, таймаут 600 с трактуется как отбитая атака.
func step(dt: float) -> void:
	if phase != Phase.RUNNING:
		return
	duration += dt
	if peace:
		sim.step(dt)
		return
	if mode == Mode.ABSTRACT:
		att_power -= def_power * 0.012 * dt
		def_power -= att_power * 0.025 * dt
		struct_taken = int(clampf((1.0 - def_power / def_power0) * struct_total, 0.0, float(struct_total)))
		if def_power <= 0.0:
			phase = Phase.ATTACKER_WON
		elif att_power <= 0.0:
			phase = Phase.DEFENDER_WON
		return
	if duration > 600.0:
		phase = Phase.DEFENDER_WON
		return
	if wave_list.is_empty():
		# Прежний таймер-спавн из резерва (поведение по умолчанию не меняется).
		spawn_timer -= dt
		var remaining := reserve_total()
		if spawn_timer <= 0.0 and remaining > 0:
			var n := mini(maxi(20, int(remaining * 0.6)), remaining)
			var gsize := map.gates.size()
			var i1 := randi() % gsize
			var i2 := i1 if duration <= 8.0 else (i1 + 1 + randi() % (gsize - 1)) % gsize
			var c1 := map.free_pos(map.gates[i1] * 0.96)
			var c2 := map.free_pos(map.gates[i2] * 0.96)
			for tid in reserve:
				var take := mini(int(reserve[tid]), n)
				n -= take
				reserve[tid] = int(reserve[tid]) - take
				if take > 0:
					var half := take / 2
					if half > 0:
						sim.spawn_enemies(half, c1, 4.0, type_idx(tid))
					if take - half > 0:
						sim.spawn_enemies(take - half, c2, 4.0, type_idx(tid))
			spawn_timer = maxf(3.0, 6.0 - duration * 0.02)
	else:
		# Расписание волн: спавн по достижении delay, без рандома (детерминировано).
		while wave_idx < wave_list.size() and duration >= float(wave_list[wave_idx]["delay"]):
			_spawn_wave(wave_list[wave_idx])
			wave_idx += 1
	sim.step(dt)
	struct_taken = 0
	for st in sim.structures:
		if st.team == 1:
			struct_taken += 1
	if struct_total > 0:
		if struct_taken == struct_total:
			phase = Phase.ATTACKER_WON
		elif sim.team_counts[1] == 0 and reserve_total() == 0:
			phase = Phase.DEFENDER_WON
	else:
		if sim.castle_hp <= 0.0:
			phase = Phase.ATTACKER_WON
		elif sim.team_counts[1] == 0 and reserve_total() == 0:
			phase = Phase.DEFENDER_WON


# Одна волна расписания: состав указанного типа у выбранных ворот (gate 0..3).
func _spawn_wave(w: Dictionary) -> void:
	var tid := str(w["type"])
	var take := mini(int(w["count"]), int(reserve.get(tid, 0)))
	if take <= 0:
		return
	reserve[tid] = int(reserve[tid]) - take
	var gi := clampi(int(w.get("gate", 0)), 0, map.gates.size() - 1)
	var c := map.free_pos(map.gates[gi] * 0.96)
	sim.spawn_enemies(take, c, 4.0, type_idx(tid))
