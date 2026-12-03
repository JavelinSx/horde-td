# Ядро стратегического слоя: фракции, клетки-гексы, экономика, дипломатия, ИИ и бои.
# Тикается из Game (autoload) фиксированным шагом UnitSim.TICK; бои идут в полном
# (UnitSim) или абстрактном режиме. UI читает состояние и отдаёт приказы публичными методами.
class_name StrategyCore
extends RefCounted

var radius: int = 6
var grid: SphereGrid
var start_cells: Array[Cell] = []
var center: Cell
var scouted: Dictionary = {}
# Цены/ставки/доходы переехали в data/balance/economy.json -> Balance (дефолты идентичны).
const AI_PERIOD := 15.0
# Приказы атак ИИ — отдельный частый тик, но не более 1 приказа за тик (без бурстов).
const AI_ORDER_PERIOD := 0.3
const BACKGROUND_SPEED := 8   # ускорение фоновых боёв: 8 тиков симуляции за один тик ядра
const MAX_FULL_BATTLES := 4   # лимит одновременных полных симуляций (производительность)

var planet: PlanetSurface
var factions: Array[Faction] = []
var cells: Array[Cell] = []
var battles: Array[Battle] = []
var events: Array[String] = []
var time: float = 0.0
var victory: bool = false
var defeat: bool = false
# Автоплеер: фракцию игрока ведёт та же ИИ-логика (бот tools/bot, headless x2).
var autopilot: bool = false
var _by_coord: Dictionary = {}
var _ai_timer: float = AI_PERIOD
var _ai_order_timer: float = AI_ORDER_PERIOD
var _ai_order_queue: Array = []
var _rng := RandomNumberGenerator.new()

# Постройки: база .tres + расовые производство/оборона (Balance.building_defs).
const TOWER_DEFS: Array = [
	preload("res://data/towers/arrow.tres"),
	preload("res://data/towers/cannon.tres"),
]

const RACES := [
	# Ресурсы лора: общий XP (ксенофосфат, поле gold) + материал расы (поле ore/res_focus).
	["Грозовые Кланы", Color("FFC857"), "сплавы", "сплавы"],
	["Стальной Рой", Color("9FB4C8"), "композиты", "композиты"],
	["Шипастое Племя", Color("FF3D81"), "хитин", "хитин"],
	["Пепельный Завет", Color("C86BFF"), "обсидиан", "обсидиан"],
]


# Новая партия: биомы, связность суши, нейтральные клетки и стартовые позиции фракций.
# r = частота сферической сетки (клеток 10*r^2+2; по умолчанию 6 -> 362 на всю планету).
func new_game(player_race: int, game_seed: int = 0, r: int = 6) -> void:
	Balance.ensure_loaded()
	radius = r
	grid = SphereGrid.new(r)
	scouted.clear()
	start_cells.clear()
	_rng.seed = game_seed if game_seed != 0 else randi()
	planet = PlanetSurface.new(_rng.seed)
	factions.clear()
	cells.clear()
	battles.clear()
	events.clear()
	_by_coord.clear()
	time = 0.0
	victory = false
	defeat = false
	for i in RACES.size():
		var f := Faction.new()
		f.id = i
		f.country = RACES[i][0]
		f.color = RACES[i][1]
		f.res_focus = RACES[i][2]
		f.res_next = RACES[i][3]
		f.focus = f.res_focus
		f.is_player = i == player_race
		f.gold = Balance.economy["start_gold"]
		f.ores[f.res_focus] = Balance.economy["start_ore"]
		factions.append(f)
	# Правило: раса игрока всегда зелёная; её прежний цвет отдаём конфликтующей фракции.
	var green := Color("4DFF88")
	var old_col := factions[player_race].color
	factions[player_race].color = green
	for f in factions:
		if f.id != player_race and f.color == green:
			f.color = old_col
	for i in grid.count:
		var c := Cell.new()
		c.id = i
		c.coord = grid.coords[i]
		c.neighbor_ids = grid.neighbor_ids[i]
		c.biome = planet.biome_at_dir(grid.centers[i])
		cells.append(c)
		_by_coord[c.coord] = c
	# Старты фракций — 4 тетраэдральных направления (максимально разнесены по сфере).
	var dirs := [Vector3(1, 1, 1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(-1, -1, 1)]
	for d in dirs:
		var sc := cell_at_dir(d.normalized())
		if sc.biome == PlanetSurface.Biome.OCEAN:
			sc.biome = PlanetSurface.Biome.SHORE
		start_cells.append(sc)
	center = cell_at_dir(Vector3(0, 0, 1))
	if center.biome == PlanetSurface.Biome.OCEAN:
		center.biome = PlanetSurface.Biome.SHORE
	_limit_ocean_clusters()
	_connect_land(start_cells[0])
	# Диапазоны доходов/аванпостов/ресурсов — из Balance (дефолты = прежние значения).
	var cdef: Dictionary = Balance.cells["defaults"]
	var ocr: Array = cdef["outpost_count_range"]
	var ogr: Array = cdef["outpost_garrison_range"]
	var rdef: Dictionary = Balance.resources["defaults"]
	var igr: Array = rdef["income_gold_range"]
	var ior: Array = rdef["income_ore_range"]
	var rcr: Array = rdef["resource_count_range"]
	for c in cells:
		c.map_seed = _rng.randi()
		c.garrison = {}
		if c.biome == PlanetSurface.Biome.OCEAN:
			c.income = 0.0
			c.ore_income = 0.0
			continue
		var ccfg := Balance.cell_cfg(c.coord)
		var rcfg := Balance.resource_cfg(c.coord)
		c.ore_type = str(rcfg["ore_type"]) if rcfg.has("ore_type") else RACES[_rng.randi() % RACES.size()][2]
		c.ore_income = float(rcfg["income_ore"]) if rcfg.has("income_ore") else _rng.randf_range(float(ior[0]), float(ior[1]))
		c.income = float(rcfg["income_gold"]) if rcfg.has("income_gold") else _rng.randf_range(float(igr[0]), float(igr[1]))
		var outposts := int(ccfg["outpost_count"]) if ccfg.has("outpost_count") else int(ocr[0]) + _rng.randi() % (int(ocr[1]) - int(ocr[0]) + 1)
		for k in outposts:
			c.structures.append(CellStructure.new(CellStructure.Kind.OUTPOST, -1))
			c.outpost_garrison.append(int(ogr[0]) + _rng.randi() % (int(ogr[1]) - int(ogr[0]) + 1))
		if rcfg.has("resources"):
			for re in rcfg["resources"]:
				c.resource_types.append(str(re.get("type", "")))
		else:
			var res_count := int(rcr[0]) + _rng.randi() % (int(rcr[1]) - int(rcr[0]) + 1)
			for k in res_count:
				c.resource_types.append(RACES[_rng.randi() % RACES.size()][2])
		if _rng.randf() < float(ccfg.get("fortress_chance", cdef["fortress_chance"])):
			c.structures.append(CellStructure.new(CellStructure.Kind.FORTRESS, -1))
	for i in factions.size():
		var c := start_cells[i]
		c.owner = i
		# Стартовый гарнизон — пехота своей расы (ростер), не legacy warrior.
		var rk := Balance.race_of_faction(i)
		var inf_id := "%s_infantry" % rk if rk != "" else "warrior"
		c.garrison = {inf_id: 60}
		c.income = Balance.economy["start_income"]
		c.structures.clear()
		c.structures.append(CellStructure.new(CellStructure.Kind.FORTRESS, i))
		c.structures.append(CellStructure.new(CellStructure.Kind.OUTPOST, i))
		c.structures.append(CellStructure.new(CellStructure.Kind.OUTPOST, i))
		c.outpost_garrison = [0, 0]
		c.resource_types = [factions[i].res_focus]
	# Стартовые войны из cells.json (по умолчанию пусто — все в мире).
	for pair in Balance.cells["starting_wars"]:
		factions[int(pair[0])].set_relation(int(pair[1]), "war")
		factions[int(pair[1])].set_relation(int(pair[0]), "war")
	_log("Начало партии: %s" % factions[player_race].country)


func at(coord: Vector2i) -> Cell:
	return _by_coord.get(coord)


# Ближайшая клетка к направлению на сфере (пикинг/старты); сетка мала — линейный проход.
func cell_at_dir(dir: Vector3) -> Cell:
	return cells[grid.cell_at_dir(dir)]


# Дробит большие океаны: кластеры больше MAX_OCEAN_CLUSTER клеток урезаются до побережья.
func _limit_ocean_clusters() -> void:
	for pass_n in 40:
		var seen: Dictionary = {}
		var changed := false
		for c in cells:
			if c.biome != PlanetSurface.Biome.OCEAN or seen.has(c.id):
				continue
			var group: Array[Cell] = []
			var queue: Array[Cell] = [c]
			seen[c.id] = true
			var head := 0
			while head < queue.size():
				var cur := queue[head]
				head += 1
				group.append(cur)
				for n in neighbors(cur):
					if n.biome == PlanetSurface.Biome.OCEAN and not seen.has(n.id):
						seen[n.id] = true
						queue.append(n)
			if group.size() <= PlanetSurface.MAX_OCEAN_CLUSTER:
				continue
			group.sort_custom(func(a, b): return a.id < b.id)
			for i in range(PlanetSurface.MAX_OCEAN_CLUSTER, group.size()):
				group[i].biome = PlanetSurface.Biome.SHORE
			changed = true
		if not changed:
			return


# Вся суша достижима от старта: океан у недостижимых островов становится побережьем, пока не сойдётся.
func _connect_land(start: Cell) -> void:
	for pass_n in 60:
		var seen: Dictionary = {}
		var queue: Array[Cell] = [start]
		seen[start.id] = true
		var head := 0
		while head < queue.size():
			var cur := queue[head]
			head += 1
			for n in neighbors(cur):
				if n.biome != PlanetSurface.Biome.OCEAN and not seen.has(n.id):
					seen[n.id] = true
					queue.append(n)
		var changed := false
		for c in cells:
			if c.biome == PlanetSurface.Biome.OCEAN or seen.has(c.id):
				continue
			for n in neighbors(c):
				if n.biome == PlanetSurface.Biome.OCEAN:
					n.biome = PlanetSurface.Biome.SHORE
					changed = true
		if not changed:
			return


func neighbors(c: Cell) -> Array[Cell]:
	var out: Array[Cell] = []
	for nid in c.neighbor_ids:
		out.append(cells[nid])
	return out


func player_id() -> int:
	for f in factions:
		if f.is_player:
			return f.id
	return -1


# Главный тик: доходы/переводы/найм, бои (просматриваемый — реалтайм, фоновые — ускоренно),
# туман войны, элиминация фракций, ход ИИ и проверка победы.
func tick(dt: float) -> void:
	time += dt
	for f in factions:
		f.dev = 0
	for c in cells:
		if c.owner >= 0:
			var f := factions[c.owner]
			f.gold += c.income_gold() * dt
			f.ores[c.ore_type] = f.ores.get(c.ore_type, 0.0) + c.income_ore() * dt
			for st in c.structures:
				for b in st.buildings:
					if b.ready():
						f.dev += b.level
						if b.def.income_ore > 0.0:
							f.ores[f.focus] = f.ores.get(f.focus, 0.0) + b.def.income_ore * b.level * dt
					if b.build_left > 0.0:
						b.build_left -= dt
						if b.build_left <= 0.0:
							st.max_hp += b.def.hp_bonus * b.level
							st.hp += b.def.hp_bonus * b.level
			var ti := 0
			while ti < c.transfer_in.size():
				var tr: Dictionary = c.transfer_in[ti]
				tr["left"] = float(tr["left"]) - dt
				if float(tr["left"]) <= 0.0:
					for tid in tr["counts"]:
						c.garrison[tid] = int(c.garrison.get(tid, 0)) + int(tr["counts"][tid])
					c.transfer_in.remove_at(ti)
				else:
					ti += 1
			var qi := 0
			while qi < c.hire_queue.size():
				var e: Dictionary = c.hire_queue[qi]
				e["left"] = float(e["left"]) - dt
				if float(e["left"]) <= 0.0:
					if c.garrison_total() < c.garrison_cap():
						c.garrison[e["type"]] = c.garrison.get(e["type"], 0) + 1
					c.hire_queue.remove_at(qi)
				else:
					qi += 1
	# Развитые фракции (сумма уровней построек >= 12) смещают фокус на продвинутый ресурс.
	for f in factions:
		if f.dev >= 12 and f.focus == f.res_focus:
			f.focus = f.res_next
			_log("%s: фокус ресурсов смещён на %s" % [f.country, f.focus])
	var pid := player_id()
	for c in cells:
		if c.owner == pid:
			for n in neighbors(c):
				scouted[n.id] = true
	var full_count := 0
	for b in battles:
		if b.mode == Battle.Mode.FULL and not b.viewed:
			full_count += 1
	for b in battles.duplicate():
		if b.viewed:
			b.step(UnitSim.TICK)
		elif b.mode == Battle.Mode.FULL:
			for i in BACKGROUND_SPEED:
				b.step(UnitSim.TICK)
		elif _is_important(b) and full_count < MAX_FULL_BATTLES:
			b.materialize()
			full_count += 1
			for i in BACKGROUND_SPEED:
				b.step(UnitSim.TICK)
		else:
			b.step(dt)
		if b.mode == Battle.Mode.FULL:
			for i in b.cs_list.size():
				b.cs_list[i].hp = b.sim.structures[i].hp
				b.cs_list[i].max_hp = b.sim.structures[i].max_hp
			for dname in b.sim.destroyed:
				_log("Осада: разрушена постройка %s в %s" % [dname, _cell_name(cells[b.cell_id])])
			b.sim.destroyed.clear()
			if b.defender >= 0 and not factions[b.defender].is_player and b.duration > 20.0 and b.sim.team_counts[0] < 10:
				retreat(cells[b.cell_id])
		if b.phase != Battle.Phase.RUNNING:
			_finish_battle(b)
	for f in factions:
		if f.eliminated:
			continue
		var owns := false
		for c in cells:
			if c.owner == f.id:
				owns = true
				break
		if not owns:
			f.eliminated = true
			_log("Раса %s eliminated" % f.country)
			if f.is_player:
				defeat = true
	if not victory:
		_ai_timer -= dt
		if _ai_timer <= 0.0:
			_ai_timer = AI_PERIOD
			_ai_turn()
		_ai_order_timer -= dt
		if _ai_order_timer <= 0.0:
			_ai_order_timer = AI_ORDER_PERIOD
			_ai_order_turn()
		_check_victory()


# Приказ атаки: проверка соседства/гарнизона; война объявляется автоматически,
# бои с участием игрока всегда полные (full).
func order_attack(src: Cell, dst: Cell, counts: Dictionary) -> bool:
	if src == null or dst == null or src.owner < 0:
		return false
	if dst.biome == PlanetSurface.Biome.OCEAN:
		return false
	if not src.is_adjacent(dst) or dst.owner == src.owner or dst.battle != null:
		return false
	var force := 0
	for tid in counts:
		if int(counts[tid]) < 0 or int(counts[tid]) > int(src.garrison.get(tid, 0)):
			return false
		force += int(counts[tid])
	if force < 1:
		return false
	if dst.owner >= 0:
		_declare_war(src.owner, dst.owner)
	for tid in counts:
		src.garrison[tid] = int(src.garrison.get(tid, 0)) - int(counts[tid])
	var full := src.owner == player_id() or dst.owner == player_id()
	_start_battle(dst, src.owner, counts, full)
	_log("%s атакует %s (%d воинов)" % [factions[src.owner].country, _cell_name(dst), force])
	return true


func faction_garrison(fid: int) -> int:
	var s := 0
	for c in cells:
		if c.owner == fid:
			s += c.garrison_total()
	return s


# Туман войны: видно своё, разведанное, союзное и соседнее со своими клетками.
func info_visible(c: Cell) -> bool:
	if c.biome == PlanetSurface.Biome.OCEAN:
		return true
	var pid := player_id()
	if c.owner == pid or scouted.has(c.id):
		return true
	if c.owner >= 0 and factions[pid].relation_to(c.owner) == "ally":
		return true
	for n in neighbors(c):
		if n.owner == pid:
			return true
	return false


func scout(c: Cell) -> bool:
	var f := factions[player_id()]
	var cost: float = Balance.economy["scout_cost"]
	if scouted.has(c.id) or f.gold < cost:
		return false
	f.gold -= cost
	scouted[c.id] = true
	_log("Разведка: %s" % _cell_name(c))
	return true


# Перевод войск между своими соседними клетками; прибывают с задержкой 4 с (transfer_in).
func transfer(src: Cell, dst: Cell, counts: Dictionary) -> bool:
	if src == null or dst == null or src.owner < 0 or src.owner != dst.owner:
		return false
	if not src.is_adjacent(dst):
		return false
	var total := 0
	for tid in counts:
		if int(counts[tid]) > int(src.garrison.get(tid, 0)):
			return false
		total += int(counts[tid])
	if total < 1:
		return false
	for tid in counts:
		src.garrison[tid] = int(src.garrison.get(tid, 0)) - int(counts[tid])
	dst.transfer_in.append({"counts": counts.duplicate(), "left": Balance.economy["transfer_delay"]})
	_log("Перевод войск: %s → %s (%d)" % [_cell_name(src), _cell_name(dst), total])
	return true


# Союз принимается, только если проситель не слабее 80% гарнизона партнёра.
func propose_alliance(a: int, b: int) -> bool:
	if a == b or factions[a].relation_to(b) != "peace":
		return false
	if faction_garrison(a) < faction_garrison(b) * 0.8:
		return false
	factions[a].set_relation(b, "ally")
	factions[b].set_relation(a, "ally")
	_log("Союз: %s и %s" % [factions[a].country, factions[b].country])
	return true


# Мир принимается, если противник не сильнее просителя в 1.3 раза.
func propose_peace(a: int, b: int) -> bool:
	if factions[a].relation_to(b) != "war":
		return false
	if faction_garrison(b) > faction_garrison(a) * 1.3:
		return false
	factions[a].set_relation(b, "peace")
	factions[b].set_relation(a, "peace")
	_log("Мир: %s и %s" % [factions[a].country, factions[b].country])
	return true


func player_diplomacy(target_fid: int, action: String) -> bool:
	var pid := player_id()
	match action:
		"ally":
			return propose_alliance(pid, target_fid)
		"peace":
			return propose_peace(pid, target_fid)
		"war":
			_declare_war(pid, target_fid)
			return true
	return false


# Бой «важен», если участвует игрок или идёт рядом с его клетками — получает полную симуляцию.
func _is_important(b: Battle) -> bool:
	var pid := player_id()
	if b.attacker == pid or b.defender == pid:
		return true
	var c := cells[b.cell_id]
	for q in neighbors(c):
		if q.owner == pid:
			return true
	return false


func _declare_war(a: int, b: int) -> void:
	if factions[a].relation_to(b) != "war":
		factions[a].set_relation(b, "war")
		factions[b].set_relation(a, "war")
		_log("Война: %s против %s" % [factions[a].country, factions[b].country])


func _start_battle(target: Cell, attacker: int, counts: Dictionary, full: bool) -> void:
	var b := Battle.new()
	var def_col := UiTheme.DEAD if target.owner < 0 else factions[target.owner].color
	b.setup(target, attacker, counts, full, def_col, factions[attacker].color)
	target.battle = b
	battles.append(b)


static func tower_def(id: String) -> TowerDef:
	for d in TOWER_DEFS:
		if d.id == id:
			return d
	return null


func place_tower(c: Cell, id: String, pos: Vector2) -> bool:
	if c.owner < 0:
		return false
	var d := tower_def(id)
	var f := factions[c.owner]
	if d == null or f.gold < d.cost_gold or f.ores.get(f.focus, 0.0) < d.cost_ore:
		return false
	f.gold -= d.cost_gold
	f.ores[f.focus] = f.ores.get(f.focus, 0.0) - d.cost_ore
	c.towers.append(SimTower.new(d, pos))
	return true


func sell_tower(c: Cell, idx: int) -> bool:
	if idx < 0 or idx >= c.towers.size():
		return false
	var tw := c.towers[idx]
	factions[c.owner].gold += int(tw.def.cost_gold * Balance.economy["sell_refund"] * tw.level)
	c.towers.remove_at(idx)
	return true


func upgrade_tower(c: Cell, idx: int) -> bool:
	if idx < 0 or idx >= c.towers.size():
		return false
	var tw := c.towers[idx]
	var f := factions[c.owner]
	var cost: float = tw.def.cost_gold * tw.level * Balance.economy["upgrade_cost_mult"]
	if tw.level >= tw.def.max_level or f.gold < cost:
		return false
	f.gold -= cost
	tw.level += 1
	return true


func cycle_tower_priority(c: Cell, idx: int) -> void:
	if idx >= 0 and idx < c.towers.size():
		c.towers[idx].priority = (c.towers[idx].priority + 1) % 3


static func build_def(id: String) -> BuildingDef:
	Balance.ensure_loaded()
	for d in Balance.building_defs:
		if d.id == id:
			return d
	return null


static func unit_def(id: String) -> UnitDef:
	Balance.ensure_loaded()
	for d in Balance.unit_defs:
		if d.id == id:
			return d
	return null


# Строительство: одна постройка каждого типа на структуру, лимит слотов, расовые ограничения.
func build(c: Cell, si: int, id: String) -> bool:
	if c.owner < 0 or si < 0 or si >= c.structures.size():
		return false
	if c.battle != null and c.battle.defender != c.owner:
		return false
	var st := c.structures[si]
	if st.ruined or st.buildings.size() >= st.slots() or st.find_building(id) != null:
		return false
	var d := build_def(id)
	var f := factions[c.owner]
	if d == null or (d.race_limit >= 0 and d.race_limit != c.owner):
		return false
	if f.gold < d.cost_gold or f.ores.get(f.focus, 0.0) < d.cost_ore:
		return false
	f.gold -= d.cost_gold
	f.ores[f.focus] = f.ores.get(f.focus, 0.0) - d.cost_ore
	st.buildings.append(Building.new(d, d.build_time))
	_log("%s строит %s в %s" % [f.country, d.display_name, _cell_name(c)])
	return true


func upgrade(c: Cell, si: int, id: String) -> bool:
	if c.owner < 0 or si < 0 or si >= c.structures.size():
		return false
	var st := c.structures[si]
	var b := st.find_building(id)
	if b == null or not b.ready() or b.level >= b.def.max_level:
		return false
	var f := factions[c.owner]
	var cg: float = b.def.cost_gold * b.level * Balance.economy["upgrade_cost_mult"]
	var co: float = b.def.cost_ore * b.level * Balance.economy["upgrade_cost_mult"]
	if f.gold < cg or f.ores.get(f.focus, 0.0) < co:
		return false
	f.gold -= cg
	f.ores[f.focus] = f.ores.get(f.focus, 0.0) - co
	b.level += 1
	st.max_hp += b.def.hp_bonus
	st.hp += b.def.hp_bonus
	return true


# Починка HP: во время обороны лечим структуру прямо в симуляции боя, иначе — в клетке.
func repair_hp(c: Cell, si: int) -> bool:
	if c.owner < 0 or si < 0 or si >= c.structures.size():
		return false
	var f := factions[c.owner]
	var cost: float = Balance.economy["repair_hp_cost"]
	var amount: float = Balance.economy["repair_hp_amount"]
	if f.gold < cost:
		return false
	if c.battle != null and c.battle.defender == c.owner and si < c.battle.sim.structures.size():
		var st := c.battle.sim.structures[si]
		if st.hp >= st.max_hp:
			return false
		f.gold -= cost
		st.hp = minf(st.max_hp, st.hp + amount)
		return true
	var cs := c.structures[si]
	if cs.hp >= cs.max_hp:
		return false
	f.gold -= cost
	cs.hp = minf(cs.max_hp, cs.hp + amount)
	return true


# Отступление: выжившие уходят в свою клетку (сначала соседнюю), бой считается проигранным.
func retreat(c: Cell) -> bool:
	var b := c.battle
	if b == null or b.phase != Battle.Phase.RUNNING:
		return false
	var surv := b.survivors(0)
	var dest: Cell = null
	for n in neighbors(c):
		if n.owner == b.defender:
			dest = n
			break
	if dest == null:
		for cc in cells:
			if cc.owner == b.defender:
				dest = cc
				break
	if dest != null:
		for tid in surv:
			dest.garrison[tid] = int(dest.garrison.get(tid, 0)) + int(surv[tid])
	_log("Отступление: %s из %s" % [factions[b.defender].country, _cell_name(c)])
	b.phase = Battle.Phase.ATTACKER_WON
	return true


func repair(c: Cell, si: int) -> bool:
	if c.owner < 0 or si < 0 or si >= c.structures.size():
		return false
	var st := c.structures[si]
	if not st.ruined:
		return false
	var f := factions[c.owner]
	var gold_cost: float = Balance.economy["repair_ruin_gold"]
	var ore_cost: float = Balance.economy["repair_ruin_ore"]
	if f.gold < gold_cost or f.ores.get(f.focus, 0.0) < ore_cost:
		return false
	f.gold -= gold_cost
	f.ores[f.focus] = f.ores.get(f.focus, 0.0) - ore_cost
	st.ruined = false
	st.hp = st.max_hp
	_log("%s восстанавливает структуру в %s" % [f.country, _cell_name(c)])
	return true


# Найм: нужна готовая постройка нужного типа; очередь с временем на каждого юнита.
func hire(c: Cell, type_id: String, n: int) -> bool:
	if c.owner < 0 or c.battle != null or n < 1:
		return false
	var d := unit_def(type_id)
	var ok := false
	for st in c.structures:
		if st.ruined:
			continue
		for b in st.buildings:
			# Расовые юниты открываются производственным зданием своей расы.
			if b.ready() and (b.def.hire_type == type_id or (d != null and d.race != "" and b.def.id == d.race + "_production")):
				ok = true
	if not ok:
		return false
	var f := factions[c.owner]
	var cost: float = d.cost_gold * n * Balance.economy["hire_cost_mult"] if d != null else 0.0
	if d == null or f.gold < cost:
		return false
	f.gold -= cost
	for k in n:
		c.hire_queue.append({"type": type_id, "left": d.hire_time * (k + 1)})
	return true


# Итог боя: захват — структуры разрушены, гарнизон = выжившие атакующих; оборона — выжившие защитников.
func _finish_battle(b: Battle) -> void:
	var c := cells[b.cell_id]
	if b.phase == Battle.Phase.ATTACKER_WON:
		var old := c.owner
		c.owner = b.attacker
		for i in c.structures.size():
			c.structures[i].owner = b.attacker
			c.structures[i].ruined = true
			c.structures[i].buildings.clear()
			c.structures[i].hp = c.structures[i].max_hp * 0.5
		c.garrison = b.survivors(1) if b.mode == Battle.Mode.FULL else {"warrior": int(b.att_power * 0.3)}
		c.income = Balance.economy["capture_income"]
		_log("Захват: %s берёт %s (крепости разрушены)" % [factions[b.attacker].country, _cell_name(c)])
		if old >= 0:
			_declare_war(b.attacker, old)
	else:
		c.garrison = b.survivors(0) if b.mode == Battle.Mode.FULL else {"warrior": int(b.def_power * 0.3)}
		if b.mode == Battle.Mode.FULL:
			for i in c.structures.size():
				c.structures[i].hp = maxf(0.0, b.sim.structures[i].hp)
		_log("Оборона: %s удерживает %s" % [factions[b.defender].country, _cell_name(c)])
	c.battle = null
	battles.erase(b)


# Победа: все крепости принадлежат игроку либо все соперники элиминированы.
func _check_victory() -> void:
	var pid := player_id()
	var all_forts := true
	for c in cells:
		if c.has_fortress() and c.owner != pid:
			all_forts = false
			break
	var others_alive := false
	for f in factions:
		if f.id != pid and not f.eliminated:
			others_alive = true
	if all_forts or not others_alive:
		victory = true
		_log("ПОБЕДА: %s захватывает планету" % factions[pid].country)


# Ход ИИ (раз в AI_PERIOD): ремонт/стройка/найм, дипломатия (союзы, предательства, мир).
# Атаки вынесены в _ai_order_turn (не более 1 приказа за 0.3 с).
func _ai_turn() -> void:
	for f in factions:
		# autopilot: бот-автоплеер ведёт фракцию игрока той же логикой (тулз tools/bot).
		if f.is_player and not autopilot:
			continue
		var threatened := false
		for c in cells:
			if c.owner != f.id:
				continue
			if c.battle != null:
				threatened = true
			for n in neighbors(c):
				if n.owner >= 0 and f.relation_to(n.owner) == "war" and n.garrison_total() > c.garrison_total():
					threatened = true
		for c in cells:
			if c.owner != f.id or c.battle != null or c.structures.is_empty():
				continue
			var st0 := c.structures[0]
			var rk := Balance.race_of_faction(f.id)
			var prod_id := "%s_production" % rk
			var def_id := "%s_defense" % rk
			if st0.ruined:
				repair(c, 0)
			elif rk != "" and st0.find_building(prod_id) == null:
				build(c, 0, prod_id)
			elif rk != "" and st0.find_building(def_id) == null and f.gold > 300:
				build(c, 0, def_id)
			elif c.hire_queue.is_empty() and c.garrison_total() < c.garrison_cap():
				if rk == "":
					hire(c, "warrior", 12 if threatened else 8)
				elif st0.find_building(prod_id) != null and st0.find_building(prod_id).ready():
					# Ростер расы: пехота основой, остальные роли ситуативно.
					var roles: Dictionary = Balance.roster[rk]["units"]
					var pick := "infantry"
					var roll := _rng.randf()
					if threatened and roll < 0.35:
						pick = roles.keys()[1]
					elif roll < 0.25:
						pick = roles.keys()[2]
					elif roll < 0.35 and f.gold > 250:
						pick = roles.keys()[3]
					hire(c, str(roles[pick]), 12 if threatened else 8)
		for oid in f.relations.keys().duplicate():
			var rel: String = f.relations[oid]
			if rel == "ally":
				for eid in factions[oid].relations.keys().duplicate():
					if factions[oid].relations[eid] == "war" and f.relation_to(eid) == "peace":
						_declare_war(f.id, eid)
						_log("Совместная война: %s вступает за %s" % [f.country, factions[oid].country])
				if _rng.randf() < 0.1:
					for c in cells:
						if c.owner == oid and c.garrison_total() < 20:
							for n in neighbors(c):
								if n.owner == f.id and n.garrison_total() > 60:
									_declare_war(f.id, oid)
									_log("Предательство: %s разрывает союз с %s" % [f.country, factions[oid].country])
									break
			elif rel == "war":
				if faction_garrison(f.id) < faction_garrison(oid) * 0.6:
					propose_peace(f.id, oid)
		# Цели оцениваются раз в AI_PERIOD (как раньше), но приказы уходят в очередь:
		# исполнитель раздаёт их по 1 за 0.3 с — темп прежний, бурстов нет.
		var candidates: Array = []
		for c in cells:
			if c.owner != f.id or c.battle != null or c.garrison_total() < 40:
				continue
			for q in neighbors(c):
				if q.owner == f.id or q.battle != null or q.biome == PlanetSurface.Biome.OCEAN:
					continue
				if q.owner >= 0 and f.relation_to(q.owner) == "ally":
					continue
				var force := c.garrison_total() * 0.6
				var defense := q.garrison_total()
				for s in q.structures:
					defense += s.hp * 0.1
				var score := force - defense
				if q.owner < 0:
					score += 20.0
				if q.resource_types.has(f.focus):
					score += 15.0
				if score > 10.0:
					candidates.append([score, c, q])
		candidates.sort_custom(func(a, b): return a[0] > b[0])
		var executed := 0
		var used_dst: Dictionary = {}
		for cand in candidates:
			if executed >= 3:
				break
			var dst: Cell = cand[2]
			if used_dst.has(dst.id):
				continue
			used_dst[dst.id] = true
			var src: Cell = cand[1]
			var send: Dictionary = {}
			for tid in src.garrison:
				send[tid] = int(int(src.garrison[tid]) * 0.6)
			_ai_order_queue.append([src.id, dst.id, send])
			executed += 1
# Исполнитель очереди приказов (раз в AI_ORDER_PERIOD): не более 1 атаки за тик.
# Устаревшие приказы отбрасываются: order_attack сам ревалидирует соседство/гарнизон/бой.
func _ai_order_turn() -> void:
	if _ai_order_queue.is_empty():
		return
	var entry: Array = _ai_order_queue.pop_front()
	order_attack(cells[entry[0]], cells[entry[1]], entry[2])


func _cell_name(c: Cell) -> String:
	return "(%d,%d)" % [c.coord.x, c.coord.y]


# Лог событий с таймстампом; кольцевой буфер на 60 записей для HUD.
func _log(msg: String) -> void:
	events.append("[%05.1f] %s" % [time, msg])
	if events.size() > 60:
		events.pop_front()
