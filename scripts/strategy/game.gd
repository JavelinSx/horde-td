# Autoload Game: глобальная точка входа — владеет StrategyCore, переключает сцены
# (надмирье <-> бой/клетка), тикает стратегию фиксированным шагом UnitSim.TICK
# и отдаёт рендеру alpha интерполяции между тиками (tick_alpha).
extends Node

var core := StrategyCore.new()
var peace_views: Dictionary = {}
var viewed_battle: Battle = null
var control_enabled: bool = false
var tick_alpha: float = 0.0
# Dev: стартовая дистанция камеры клетки (--demo-lod1) для проверки LOD1.
var debug_dist: float = 0.0
# Нагрузочный прогон (--load-bot[=N]): окно открыто, рендер живой, скорость xN,
# монитор метрик пишет tools/out/load_log.jsonl; --load-secs=S — автозавершение.
var load_mode: bool = false
var load_speed: float = 2.0
var load_secs: float = 0.0
# Stress-замер моделей (--stress-models=N): N юнитов в гексе полной детализацией,
# сим заморожен — чистая стоимость рендера; метрики пишет монитор как у load-bot.
var stress_models: int = 0
# --stress-lod: замер с работающим LOD (sampling выключен, бакеты по экранному px).
var stress_lod: bool = false
# --stress-type: тип юнита стресс-гарнизона (проверка расовых мешей ростера).
var stress_type := "warrior"
# --stress-enemy=N + --stress-live: живой сим с атакующими для записи движения
# (диагностика дёрганья); без них стресс заморожен ради чистой стоимости рендера.
var stress_enemy := 0
var stress_live := false
# --repr-step=N: шаг представителей ближней стадии (каждый N-й юнит armies).
var repr_step: int = 2
# --demo-garrison=<tid>:<n>: состав гарнизона демо-боя (тест дальнобойных залпов).
var demo_garrison: String = ""
# Цвет затухания, с которым должна открыться следующая сцена ("black"/"white"/""):
# выставляется анимацией перехода и потребляется сценой в _ready.
var pending_fade: String = ""
# Прогрев карт гексов: генерация 450x450 идёт в фоновом потоке при выделении гекса,
# чтобы к моменту входа карта была готова (чёрный экран прячет только сборку меша).
var map_cache: Dictionary = {}
# Оконный кэш <=16 карт, состав ведёт воркер (_cache_worker): приоритет 1 — захваченные
# игроком гексы, 2 — соседние (фокус/фронтир), 3 — интенсивно посещаемые (тепло посещений).
# Слабо интенсивные участки не прогреваются: ленивая догрузка при сдвиге фокуса туда.
var map_window: Array[int] = []
var visit_heat: Dictionary = {}
var _focus_id: int = -1
var _worker_timer: float = 0.0
var _prewarm_busy: Dictionary = {}
var _prewarm_mutex := Mutex.new()
var _prewarm_done: Array = []
var _prewarm_tasks: Array[int] = []


# Выход обязан дождаться фоновых генераций: иначе GDScript-модуль выгружается
# под работающим потоком и процесс падает на shutdown.
func _exit_tree() -> void:
	for tid in _prewarm_tasks:
		WorkerThreadPool.wait_for_task_completion(tid)
	_prewarm_tasks.clear()


static func biome_key(b: int) -> String:
	match b:
		PlanetSurface.Biome.SHORE:
			return "shore"
		PlanetSurface.Biome.RUIN:
			return "ruin"
	return "land"


func set_map_focus(c: Cell) -> void:
	if c == null:
		return
	_focus_id = c.id
	_cache_worker()


# Интенсивность посещений: выделение +1, вход +3; затухает в воркере.
func note_visit(id: int, w: float) -> void:
	visit_heat[id] = float(visit_heat.get(id, 0.0)) + w


func _cache_worker() -> void:
	for k in visit_heat.keys():
		var v: float = float(visit_heat[k]) * 0.95
		if v < 0.05:
			visit_heat.erase(k)
		else:
			visit_heat[k] = v
	var dist := _focus_distances()
	var desired: Array[int] = []
	var in_set: Dictionary = {}
	var owned: Array = []
	for c in core.cells:
		if c.owner == core.player_id():
			owned.append(c.id)
	owned.sort_custom(func(a, b):
		var da: int = int(dist.get(a, 99))
		var db: int = int(dist.get(b, 99))
		if da != db:
			return da < db
		return float(visit_heat.get(a, 0.0)) > float(visit_heat.get(b, 0.0)))
	for id in owned:
		if desired.size() >= 16:
			break
		desired.append(id)
		in_set[id] = true
	var neigh: Array = []
	if _focus_id >= 0:
		for n in core.neighbors(core.cells[_focus_id]):
			neigh.append(n.id)
	for id in owned:
		for n in core.neighbors(core.cells[id]):
			neigh.append(n.id)
	neigh.sort_custom(func(a, b): return int(dist.get(a, 99)) < int(dist.get(b, 99)))
	for id in neigh:
		if desired.size() >= 16:
			break
		if in_set.has(id):
			continue
		desired.append(id)
		in_set[id] = true
	var hot: Array = visit_heat.keys()
	hot.sort_custom(func(a, b): return float(visit_heat[a]) > float(visit_heat[b]))
	for id in hot:
		if desired.size() >= 16:
			break
		if in_set.has(id):
			continue
		desired.append(id)
		in_set[id] = true
	map_window = desired
	_evict_outside_window()
	_pump_prewarm()


# BFS-дистанции от фокуса по соседству гексов (для сортировки приоритетов).
func _focus_distances() -> Dictionary:
	var dist: Dictionary = {}
	if _focus_id < 0:
		return dist
	dist[_focus_id] = 0
	var queue: Array[int] = [_focus_id]
	var head := 0
	while head < queue.size():
		var id := queue[head]
		head += 1
		for n in core.neighbors(core.cells[id]):
			if dist.has(n.id):
				continue
			dist[n.id] = int(dist[id]) + 1
			queue.append(n.id)
	return dist


func _evict_outside_window() -> void:
	var keep := -1
	if viewed_battle != null:
		keep = viewed_battle.cell_id
	for id in map_cache.keys():
		if not map_window.has(id) and id != keep:
			map_cache.erase(id)
	for id in peace_views.keys():
		if not map_window.has(id) and id != keep and core.cells[id].battle == null:
			peace_views.erase(id)


# Не более 2 фоновых генераций одновременно, чтобы не отбирать CPU у игры.
func _pump_prewarm() -> void:
	for id in map_window:
		if _prewarm_busy.size() >= 2:
			return
		prewarm_map(core.cells[id])


func prewarm_map(c: Cell) -> void:
	if c == null or map_cache.has(c.id) or _prewarm_busy.has(c.id):
		return
	if _prewarm_busy.size() >= 2:
		return
	if c.battle != null and c.battle.map_ready:
		return
	Balance.ensure_loaded()
	var cfg := Balance.cell_cfg(c.coord)
	var defaults := Balance.biome_cfg(biome_key(c.biome))
	var m := GameMap.new()
	var sid := c.map_seed
	var bio := c.biome
	var cid := c.id
	# Мьютекс/очередь захватываются локально: поток не трогает Game после его free при выходе.
	var mx := _prewarm_mutex
	var done := _prewarm_done
	_prewarm_busy[cid] = true
	_prewarm_tasks.append(WorkerThreadPool.add_task(func() -> void:
		m.generate(sid, bio, cfg, defaults)
		mx.lock()
		done.append([cid, m])
		mx.unlock()))


func _process(_delta: float) -> void:
	_prewarm_mutex.lock()
	var finished := _prewarm_done.duplicate()
	_prewarm_done.clear()
	_prewarm_mutex.unlock()
	for entry in finished:
		_store_prewarm(entry[0], entry[1])
	_pump_prewarm()
	_worker_timer -= _delta
	if _worker_timer <= 0.0:
		_worker_timer = 0.5
		_cache_worker()


func _store_prewarm(id: int, m: GameMap) -> void:
	_prewarm_busy.erase(id)
	# Карта вне окна не нужна: фокус мог уйти, пока шла генерация.
	if map_window.has(id) or (viewed_battle != null and viewed_battle.cell_id == id):
		map_cache[id] = m
	_pump_prewarm()


func _inject_cached_map(b: Battle, id: int) -> void:
	if b != null and not b.map_ready and map_cache.has(id):
		b.map = map_cache[id]
		b.map_ready = true
var _acc: float = 0.0


# Новая партия + разбор CLI-аргументов (--country/--radius/--seed и демо-сценарии --demo-*).
func _ready() -> void:
	if is_inside_tree():
		UiTheme.install(get_tree())
	var player := 0
	var rad := 6
	var gseed := 0
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--country="):
			player = int(arg.trim_prefix("--country="))
		elif arg.begins_with("--radius="):
			# Частота сферической сетки: клеток 10*N^2+2 (6 -> 362, вся планета).
			rad = clampi(int(arg.trim_prefix("--radius=")), 3, 16)
		elif arg.begins_with("--seed="):
			gseed = int(arg.trim_prefix("--seed="))
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--load-bot"):
			load_mode = true
			var eq := arg.find("=")
			if eq >= 0:
				load_speed = clampf(float(arg.substr(eq + 1)), 1.0, 16.0)
		elif arg.begins_with("--load-secs="):
			load_secs = float(arg.trim_prefix("--load-secs="))
		elif arg.begins_with("--stress-models="):
			stress_models = maxi(0, int(arg.trim_prefix("--stress-models=")))
		elif arg == "--stress-lod":
			stress_lod = true
		elif arg.begins_with("--stress-type="):
			stress_type = arg.trim_prefix("--stress-type=")
		elif arg.begins_with("--stress-enemy="):
			stress_enemy = maxi(0, int(arg.trim_prefix("--stress-enemy=")))
		elif arg == "--stress-live":
			stress_live = true
		elif arg.begins_with("--repr-step="):
			repr_step = clampi(int(arg.trim_prefix("--repr-step=")), 1, 8)
		elif arg.begins_with("--demo-garrison="):
			demo_garrison = arg.trim_prefix("--demo-garrison=")
		elif arg.begins_with("--debug-dist="):
			debug_dist = float(arg.trim_prefix("--debug-dist="))
	core.new_game(player, gseed, rad)
	core.autopilot = load_mode
	if load_mode or stress_models > 0:
		add_child(load("res://scripts/load_monitor.gd").new())
	for arg in OS.get_cmdline_user_args():
		if arg == "--demo-battle":
			var src := core.start_cells[0]
			var dst: Cell = null
			for n in core.neighbors(src):
				if n.biome != PlanetSurface.Biome.OCEAN:
					dst = n
					break
			if dst != null:
				core.order_attack(src, dst, {"warrior": 60})
				call_deferred("view_battle", dst.battle, false)
		elif arg == "--demo-peace":
			call_deferred("view_cell", core.start_cells[0])
		elif arg == "--demo-neutral":
			call_deferred("view_cell", core.center)
		elif arg.begins_with("--demo-biome="):
			var want := arg.trim_prefix("--demo-biome=")
			var bi := ["ocean", "shore", "land", "ruin"].find(want)
			if bi >= 0 and bi != PlanetSurface.Biome.OCEAN:
				for c in core.cells:
					if c.biome == bi:
						call_deferred("view_cell", c)
						break
		elif arg == "--demo-defense" or arg == "--demo-lod1":
			var pc := core.start_cells[0]
			if demo_garrison != "":
				var gp := demo_garrison.split(":")
				pc.garrison = {gp[0]: int(gp[1])}
			var bd := Battle.new()
			bd.setup(pc, 1, {"warrior": 60}, true, core.factions[pc.owner].color, core.factions[1].color)
			pc.battle = bd
			core.battles.append(bd)
			if arg == "--demo-lod1":
				debug_dist = 150.0
			call_deferred("view_battle", bd, true)
		elif arg.begins_with("--demo-scale="):
			var nn := int(arg.trim_prefix("--demo-scale="))
			var half := maxi(1, nn / 2)
			var sc := core.start_cells[0]
			var sb := Battle.new()
			sc.garrison = {"warrior": half}
			sb.setup(sc, 1, {"warrior": half}, true, core.factions[sc.owner].color, core.factions[1].color)
			sc.battle = sb
			core.battles.append(sb)
			call_deferred("view_battle", sb, true)
		elif arg.begins_with("--stress-models="):
			var sc := core.start_cells[0]
			var sb := Battle.new()
			# Все N — гарнизоном (защитники спавнятся сразу); атакующих нет,
			# иначе они ушли бы в резерв волн и не отрисовались при замороженном симе.
			sc.garrison = {stress_type: stress_models}
			var att: Dictionary = {} if stress_enemy <= 0 else {stress_type: stress_enemy}
			sb.setup(sc, 1, att, true, core.factions[sc.owner].color, core.factions[1].color)
			sc.battle = sb
			core.battles.append(sb)
			call_deferred("view_battle", sb, true)
		elif arg == "--demo-towers":
			var tc := core.start_cells[0]
			core.factions[0].gold = 1000
			core.place_tower(tc, "arrow", Vector2(12, 20))
			core.place_tower(tc, "cannon", Vector2(-12, 20))
			call_deferred("view_cell", tc)
	# Стартовое окно кэша вокруг столицы игрока: соседи догружаются в фоне с первых секунд.
	set_map_focus(core.start_cells[core.player_id()])


# Аккумулятор фиксированного шага; мирный осмотр (не в core.battles) тикается здесь отдельно.
func _physics_process(delta: float) -> void:
	if stress_models > 0 and not stress_live:
		return
	_acc += delta * load_speed
	while _acc >= UnitSim.TICK:
		core.tick(UnitSim.TICK)
		if viewed_battle != null and not core.battles.has(viewed_battle):
			viewed_battle.step(UnitSim.TICK)
		_acc -= UnitSim.TICK
	tick_alpha = _acc / UnitSim.TICK


# Вход в бой: абстрактный бой материализуется в полную симуляцию перед показом.
func view_battle(b: Battle, control: bool) -> void:
	viewed_battle = b
	control_enabled = control
	if b != null:
		note_visit(b.cell_id, 3.0)
		set_map_focus(core.cells[b.cell_id])
		_inject_cached_map(b, b.cell_id)
		if b.mode == Battle.Mode.ABSTRACT:
			b.materialize()
		b.viewed = true
	get_tree().change_scene_to_file("res://scenes/main.tscn")


# Вход в клетку: мирные осмотры кэшируются по id клетки; если идёт бой — переходим в него.
func view_cell(c: Cell) -> void:
	if c.battle != null:
		peace_views.erase(c.id)
		view_battle(c.battle, c.battle.defender == core.player_id())
		return
	var b: Battle
	if peace_views.has(c.id):
		b = peace_views[c.id]
		b.sync_garrison(c)
	else:
		b = Battle.new()
		_inject_cached_map(b, c.id)
		var col := UiTheme.DEAD if c.owner < 0 else core.factions[c.owner].color
		b.setup_peace(c, col)
		peace_views[c.id] = b
	viewed_battle = b
	control_enabled = c.owner == core.player_id()
	b.viewed = true
	note_visit(c.id, 3.0)
	set_map_focus(c)
	if is_inside_tree() and get_tree() != null:
		get_tree().change_scene_to_file("res://scenes/main.tscn")


# Возврат в надмирье: снимаем viewed — бой снова тикается ядром в фоновом режиме.
func to_overworld() -> void:
	if viewed_battle != null:
		viewed_battle.viewed = false
	viewed_battle = null
	control_enabled = false
	if is_inside_tree() and get_tree() != null:
		get_tree().change_scene_to_file("res://scenes/overworld.tscn")
