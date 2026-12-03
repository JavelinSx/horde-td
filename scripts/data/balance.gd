# Balance: config-driven баланс. Грузит data/balance/*.json (schema_version 1) при старте,
# валидирует поля и применяет поверх дефолтов. Дефолты юнитов/башен — текущие .tres
# (поведение идентично), дефолты констант — в коде ниже. Невалидное поле -> дефолт + warning.
# Autoload зарегистрирован как BalanceLoader (Godot запрещает autoload с именем class_name);
# игровой код обращается к статическому классу Balance. Работает и без autoload
# (headless --script тесты): состояние статическое, ensure_loaded() идемпотентен.
class_name Balance
extends Node

const SCHEMA_VERSION := 1
const DIR := "res://data/balance/"

# Порядок обязан совпадать с индексами unit_defs и Battle.type_idx.
# База (10 .tres) + расовый ростер из races.json, дописываемый при загрузке.
static var UNIT_PATHS: Array = [
	"warrior", "grunt", "archer", "cavalry", "spearman",
	"knight", "golem", "berserk", "necromancer", "catapult",
]
const TOWER_PATHS := ["arrow", "cannon"]
const BUILD_PATHS := [
	"barracks", "range", "stable", "walls", "watchtower", "market", "forge",
	"spear_hall", "knight_order", "assembly", "den", "altar", "siege_yard",
]

static var _loaded := false

# Те же .tres-инстансы, что в UnitSim.defs() / StrategyCore.TOWER_DEFS (кэш ресурсов Godot):
# JSON-оверрайды применяются прямо к ним, поэтому весь игровой код читает уже настроенные defs.
static var unit_defs: Array = []
static var tower_defs: Array = []
static var building_defs: Array = []
# Расовый ростер: race -> {faction, units: role -> id, buildings: kind -> id}.
static var roster: Dictionary = {}


static func race_of_faction(idx: int) -> String:
	for r in roster:
		if int(roster[r]["faction"]) == idx:
			return r
	return ""

# Глобальные тюнинги симуляции (дефолты = бывший хардкод UnitSim).
static var player_aggro := 9.0
static var enemy_aggro := 7.0
static var sep_strength := 4.0
static var sep_radius_factor := 0.62
static var melee_contact_factor := 0.9
static var melee_contact_pad := 0.15
static var attack_cd := 0.9
static var combat_aggro_bonus := 6.0
static var castle_radius := 10.0
static var castle_dmg := 2.0
static var base_size := 0.9
static var min_size := 0.3
static var base_count := 60.0
static var counter_matrix: Array = [
	[1.0, 0.7, 1.0, 1.4],
	[1.4, 1.0, 0.7, 1.0],
	[1.0, 1.5, 1.0, 0.7],
	[0.7, 1.0, 1.6, 1.0],
]

# Секции конфигов (после загрузки всегда содержат валидные дефолты).
static var waves: Dictionary = {}
static var resources: Dictionary = {}
static var cells: Dictionary = {}
static var economy: Dictionary = {}
static var squads: Dictionary = {}

const ECONOMY_DEFAULTS := {
	# Лор: gold = XP (ксенофосфат), ore = материал расы; ключи schema сохранены.
	"start_gold": 200.0, "start_ore": 30.0,
	"start_income": 2.0, "capture_income": 2.0,
	"garrison_cap": 150.0,
	"scout_cost": 20.0, "transfer_delay": 4.0,
	"repair_hp_cost": 40.0, "repair_hp_amount": 60.0,
	"repair_ruin_gold": 80.0, "repair_ruin_ore": 20.0,
	"upgrade_cost_mult": 1.0, "sell_refund": 0.5, "hire_cost_mult": 1.0,
}

const RESOURCE_DEFAULTS := {
	"income_gold_range": [0.5, 1.5],
	"income_ore_range": [0.3, 1.2],
	"resource_count_range": [1.0, 3.0],
}

const CELL_DEFAULTS := {
	"outpost_count_range": [1.0, 3.0],
	"outpost_garrison_range": [10.0, 16.0],
	"fortress_chance": 0.25,
}

const BIOME_DEFAULTS := {
	"land": {"tree_threshold": 0.62, "tree_probability": 0.6, "rock_threshold": 0.74, "rock_probability": 0.48, "rivers_min": 1.0, "rivers_max": 2.0},
	"shore": {"tree_threshold": 0.72, "tree_probability": 0.4, "rock_threshold": 0.82, "rock_probability": 0.3, "rivers_min": 2.0, "rivers_max": 3.0},
	"ruin": {"tree_threshold": 0.80, "tree_probability": 0.25, "rock_threshold": 0.55, "rock_probability": 0.65, "rivers_min": 1.0, "rivers_max": 1.0},
}

# Размеры отрядов per type (набор 10/30/50/100), сбор/марш, melee-ёмкость.
# Данные для будущей squad-механики (docs/squad_flow_design.md) — пока не влияют на симуляцию.
const SQUAD_DEFAULTS := {
	"warrior": 30.0, "grunt": 50.0, "archer": 30.0, "cavalry": 10.0, "spearman": 30.0,
	"knight": 10.0, "golem": 10.0, "berserk": 30.0, "necromancer": 10.0, "catapult": 10.0,
}


func _ready() -> void:
	ensure_loaded()


# Идемпотентная загрузка всех конфигов; безопасна до появления дерева сцены.
static func ensure_loaded() -> void:
	if _loaded:
		return
	_loaded = true
	_load_units()
	_load_towers()
	_load_buildings()
	_load_roster()
	waves = _load_waves()
	resources = _load_resources()
	cells = _load_cells()
	economy = _load_economy()
	squads = _load_squads()


# Настройки конкретного гекса (оверрайды плотности рельефа, аванпостов, крепости).
static func cell_cfg(coord: Vector2i) -> Dictionary:
	var m: Dictionary = cells.get("cells", {})
	var v = m.get("%d,%d" % [coord.x, coord.y], {})
	return v if v is Dictionary else {}


# Настройки ресурсов конкретного гекса (доход/тип/позиции).
static func resource_cfg(coord: Vector2i) -> Dictionary:
	var m: Dictionary = resources.get("cells", {})
	var v = m.get("%d,%d" % [coord.x, coord.y], {})
	return v if v is Dictionary else {}


# Плотности рельефа/реки по биому ("land"/"shore"/"ruin").
static func biome_cfg(key: String) -> Dictionary:
	var b: Dictionary = cells.get("biomes", {})
	var v = b.get(key, BIOME_DEFAULTS.get(key, BIOME_DEFAULTS["land"]))
	return v if v is Dictionary else BIOME_DEFAULTS["land"]


# --- загрузка секций ---

static func _load_units() -> void:
	for id in UNIT_PATHS:
		var d: UnitDef = load("res://data/units/%s.tres" % id)
		unit_defs.append(d)
	var cfg := _read_json("units.json")
	_apply_sim(cfg.get("sim", {}))
	var entries = cfg.get("units", {})
	if not (entries is Dictionary):
		return
	for id in entries:
		var idx := UNIT_PATHS.find(id)
		if idx < 0:
			push_warning("Balance: неизвестный юнит '%s' в units.json" % id)
			continue
		var e = entries[id]
		if not (e is Dictionary):
			continue
		var d: UnitDef = unit_defs[idx]
		d.hp = _num(e, "hp", d.hp, 0.01, 1e9)
		d.dmg = _num(e, "dmg", d.dmg, 0.0, 1e9)
		d.speed = _num(e, "speed", d.speed, 0.01, 1000.0)
		d.attack_range = _num(e, "range", d.attack_range, 0.0, 1000.0)
		d.attack_cd = _num(e, "attack_cooldown", d.attack_cd, 0.01, 3600.0)
		d.cost_gold = int(_num(e, "cost", float(d.cost_gold), 0.0, 1e9))
		d.hire_time = _num(e, "hire_time", d.hire_time, 0.01, 3600.0)
		d.counter_class = int(_num(e, "counter_class", float(d.counter_class), 0.0, 3.0))
		d.hitbox_radius = _num(e, "hitbox_radius", d.hitbox_radius, 0.01, 100.0)
		d.aggro_radius = _num(e, "aggro_radius", d.aggro_radius, -1.0, 1000.0)
		d.separation_radius = _num(e, "separation_radius", d.separation_radius, -1.0, 100.0)
		d.size = _num(e, "size", d.size, 0.01, 100.0)
		d.projectile_speed = _num(e, "projectile_speed", d.projectile_speed, 0.01, 10000.0)
		d.splash_radius = _num(e, "splash_radius", d.splash_radius, 0.0, 1000.0)
		if e.has("siege"):
			if e["siege"] is bool:
				d.siege = e["siege"]
			else:
				push_warning("Balance: siege юнита '%s' не bool — дефолт" % id)


# Глобальные тюнинги симуляции из секции sim файла units.json.
static func _apply_sim(e: Dictionary) -> void:
	player_aggro = _num(e, "player_aggro", player_aggro, 0.0, 1000.0)
	enemy_aggro = _num(e, "enemy_aggro", enemy_aggro, 0.0, 1000.0)
	sep_strength = _num(e, "sep_strength", sep_strength, 0.0, 100.0)
	sep_radius_factor = _num(e, "sep_radius_factor", sep_radius_factor, 0.01, 10.0)
	melee_contact_factor = _num(e, "melee_contact_factor", melee_contact_factor, 0.01, 10.0)
	melee_contact_pad = _num(e, "melee_contact_pad", melee_contact_pad, 0.0, 10.0)
	attack_cd = _num(e, "attack_cd", attack_cd, 0.01, 3600.0)
	combat_aggro_bonus = _num(e, "combat_aggro_bonus", combat_aggro_bonus, 0.0, 1000.0)
	castle_radius = _num(e, "castle_radius", castle_radius, 0.0, 1000.0)
	castle_dmg = _num(e, "castle_dmg", castle_dmg, 0.0, 1e9)
	base_size = _num(e, "base_size", base_size, 0.01, 100.0)
	min_size = _num(e, "min_size", min_size, 0.01, 100.0)
	base_count = _num(e, "base_count", base_count, 1.0, 1e9)
	var cm = e.get("counter_matrix", null)
	if cm is Array and cm.size() == 4:
		var ok := true
		var out: Array = []
		for row in cm:
			if not (row is Array) or row.size() != 4:
				ok = false
				break
			var r: Array = []
			for v in row:
				if not _is_num(v) or float(v) <= 0.0:
					ok = false
					break
				r.append(float(v))
			out.append(r)
		if ok:
			counter_matrix = out
		else:
			push_warning("Balance: counter_matrix невалидна — дефолт")


static func _load_towers() -> void:
	for id in TOWER_PATHS:
		var d: TowerDef = load("res://data/towers/%s.tres" % id)
		tower_defs.append(d)
	var cfg := _read_json("towers.json")
	var entries = cfg.get("towers", {})
	if not (entries is Dictionary):
		return
	for id in entries:
		var idx := TOWER_PATHS.find(id)
		if idx < 0:
			push_warning("Balance: неизвестная башня '%s' в towers.json" % id)
			continue
		var e = entries[id]
		if not (e is Dictionary):
			continue
		var d: TowerDef = tower_defs[idx]
		d.hp = _num(e, "hp", d.hp, 0.01, 1e9)
		d.dmg = _num(e, "dmg", d.dmg, 0.0, 1e9)
		d.attack_range = _num(e, "range", d.attack_range, 0.01, 1000.0)
		d.cd = _num(e, "cooldown", d.cd, 0.01, 3600.0)
		d.cost_gold = int(_num(e, "cost_gold", float(d.cost_gold), 0.0, 1e9))
		d.cost_ore = int(_num(e, "cost_ore", float(d.cost_ore), 0.0, 1e9))
		d.splash = _num(e, "splash", d.splash, 0.0, 1000.0)
		d.max_level = int(_num(e, "max_level", float(d.max_level), 1.0, 100.0))
		d.melee_capacity = int(_num(e, "melee_capacity", float(d.melee_capacity), 0.0, 10000.0))
		d.footprint = _num(e, "footprint", d.footprint, 0.01, 100.0)


static func _load_buildings() -> void:
	for id in BUILD_PATHS:
		building_defs.append(load("res://data/buildings/%s.tres" % id))


# Расовый ростер: 4 расы x 4 роли юнитов + производство/оборона. Дефы синтезируются
# из races.json (без .tres): визуал пока кубы-плейсхолдеры, модели заменятся позже.
static func _load_roster() -> void:
	var cfg := _read_json("races.json")
	var rs = cfg.get("races", {})
	if not (rs is Dictionary):
		return
	for race in rs:
		var re = rs[race]
		if not (re is Dictionary):
			continue
		var fac := int(_num(re, "faction", -1.0, 0.0, 3.0))
		if fac < 0:
			push_warning("Balance: раса '%s' без валидной faction — пропуск" % race)
			continue
		var entry := {"faction": fac, "units": {}, "buildings": {}}
		var us = re.get("units", {})
		if us is Dictionary:
			for role in us:
				var e = us[role]
				if not (e is Dictionary):
					continue
				var d := UnitDef.new()
				d.id = "%s_%s" % [race, role]
				d.display_name = str(e.get("display_name", d.id))
				d.race = race
				d.role = role
				d.hp = _num(e, "hp", d.hp, 0.01, 1e9)
				d.dmg = _num(e, "dmg", d.dmg, 0.0, 1e9)
				d.speed = _num(e, "speed", d.speed, 0.01, 1000.0)
				d.attack_range = _num(e, "range", d.attack_range, 0.0, 1000.0)
				d.attack_cd = _num(e, "attack_cooldown", d.attack_cd, 0.01, 3600.0)
				d.cost_gold = int(_num(e, "cost", float(d.cost_gold), 0.0, 1e9))
				d.hire_time = _num(e, "hire_time", d.hire_time, 0.01, 3600.0)
				d.counter_class = int(_num(e, "counter_class", float(d.counter_class), 0.0, 3.0))
				d.size = _num(e, "size", d.size, 0.01, 100.0)
				d.hitbox_radius = d.size
				d.splash_radius = _num(e, "splash_radius", d.splash_radius, 0.0, 1000.0)
				if e.get("siege") is bool:
					d.siege = e["siege"]
				unit_defs.append(d)
				UNIT_PATHS.append(d.id)
				entry["units"][role] = d.id
		var bs = re.get("buildings", {})
		if bs is Dictionary:
			for kind in bs:
				var e = bs[kind]
				if not (e is Dictionary):
					continue
				var b := BuildingDef.new()
				b.id = "%s_%s" % [race, kind]
				b.display_name = str(e.get("display_name", b.id))
				b.race_limit = fac
				b.cost_gold = int(_num(e, "cost_gold", float(b.cost_gold), 0.0, 1e9))
				b.cost_ore = int(_num(e, "cost_ore", float(b.cost_ore), 0.0, 1e9))
				b.build_time = _num(e, "build_time", b.build_time, 0.0, 3600.0)
				b.hp_bonus = _num(e, "hp_bonus", b.hp_bonus, 0.0, 1e9)
				b.income_ore = _num(e, "income_ore", b.income_ore, 0.0, 1e9)
				b.cap_add = int(_num(e, "cap_add", float(b.cap_add), 0.0, 1e9))
				b.hire_type = str(e.get("hire_type", ""))
				building_defs.append(b)
				entry["buildings"][kind] = b.id
		roster[race] = entry


# Волны: одна миссия "default"; список волн пока пуст (волновой спавнер появится позже).
static func _load_waves() -> Dictionary:
	var out := {"missions": {"default": {"mission_type": "capture", "waves": []}}}
	var cfg := _read_json("waves.json")
	var missions = cfg.get("missions", {})
	if not (missions is Dictionary):
		return out
	for mid in missions:
		var m = missions[mid]
		if not (m is Dictionary):
			continue
		var waves_out: Array = []
		var wl = m.get("waves", [])
		var last_delay := -1.0
		if wl is Array:
			for w in wl:
				if not (w is Dictionary):
					continue
				var tid := str(w.get("type", ""))
				var count := int(_num(w, "count", 0.0, 1.0, 1e9))
				var delay := _num(w, "delay", -1.0, 0.0, 1e9)
				var gate := int(_num(w, "gate", 0.0, 0.0, 3.0))
				if UNIT_PATHS.find(tid) < 0 or count <= 0 or delay < 0.0 or delay < last_delay:
					push_warning("Balance: волна %s пропущена (type/count/delay/monotonic)" % str(w))
					continue
				last_delay = delay
				waves_out.append({"type": tid, "count": count, "delay": delay, "gate": gate})
		out["missions"][mid] = {"mission_type": str(m.get("mission_type", "capture")), "waves": waves_out}
	return out


static func _load_resources() -> Dictionary:
	var out := {"defaults": RESOURCE_DEFAULTS.duplicate(true), "cells": {}}
	var cfg := _read_json("resources.json")
	var d = cfg.get("defaults", {})
	if d is Dictionary:
		for key in RESOURCE_DEFAULTS:
			out["defaults"][key] = _range_pair(d, key, RESOURCE_DEFAULTS[key])
	var c = cfg.get("cells", {})
	if c is Dictionary:
		out["cells"] = c
	return out


static func _load_cells() -> Dictionary:
	var out := {"defaults": CELL_DEFAULTS.duplicate(true), "biomes": BIOME_DEFAULTS.duplicate(true), "cells": {}, "starting_wars": []}
	var cfg := _read_json("cells.json")
	var d = cfg.get("defaults", {})
	if d is Dictionary:
		out["defaults"]["outpost_count_range"] = _range_pair(d, "outpost_count_range", CELL_DEFAULTS["outpost_count_range"])
		out["defaults"]["outpost_garrison_range"] = _range_pair(d, "outpost_garrison_range", CELL_DEFAULTS["outpost_garrison_range"])
		out["defaults"]["fortress_chance"] = _num(d, "fortress_chance", 0.25, 0.0, 1.0)
	var b = cfg.get("biomes", {})
	if b is Dictionary:
		for key in BIOME_DEFAULTS:
			var be = b.get(key, {})
			if be is Dictionary:
				for f in BIOME_DEFAULTS[key]:
					out["biomes"][key][f] = _num(be, f, BIOME_DEFAULTS[key][f], 0.0, 150.0)
	var c = cfg.get("cells", {})
	if c is Dictionary:
		out["cells"] = c
	var sw = cfg.get("starting_wars", [])
	if sw is Array:
		for pair in sw:
			if pair is Array and pair.size() == 2 and _is_num(pair[0]) and _is_num(pair[1]):
				var a := int(pair[0])
				var bb := int(pair[1])
				if a != bb and a >= 0 and a < 4 and bb >= 0 and bb < 4:
					out["starting_wars"].append([a, bb])
					continue
			push_warning("Balance: стартовая война %s невалидна — пропуск" % str(pair))
	return out


static func _load_economy() -> Dictionary:
	var out := ECONOMY_DEFAULTS.duplicate()
	var cfg := _read_json("economy.json")
	for key in ECONOMY_DEFAULTS:
		out[key] = _num(cfg, key, ECONOMY_DEFAULTS[key], 0.0, 1e9)
	return out


static func _load_squads() -> Dictionary:
	var out := {"size_options": [10.0, 30.0, 50.0, 100.0], "sizes": SQUAD_DEFAULTS.duplicate(), "muster_time": 5.0, "march_time": 8.0, "melee_capacity_default": 20.0}
	var cfg := _read_json("squads.json")
	var so = cfg.get("size_options", null)
	if so is Array and not so.is_empty():
		var ok := true
		var opts: Array = []
		for v in so:
			if not _is_num(v) or float(v) < 1.0:
				ok = false
				break
			opts.append(float(v))
		if ok:
			out["size_options"] = opts
	var sizes = cfg.get("sizes", {})
	if sizes is Dictionary:
		for id in sizes:
			if SQUAD_DEFAULTS.has(id) and _is_num(sizes[id]) and out["size_options"].has(float(sizes[id])):
				out["sizes"][id] = float(sizes[id])
			else:
				push_warning("Balance: размер отряда '%s'=%s вне набора — дефолт" % [id, str(sizes[id])])
	out["muster_time"] = _num(cfg, "muster_time", 5.0, 0.0, 3600.0)
	out["march_time"] = _num(cfg, "march_time", 8.0, 0.0, 3600.0)
	out["melee_capacity_default"] = _num(cfg, "melee_capacity_default", 20.0, 0.0, 10000.0)
	return out


# --- валидация/утилиты ---

# Чтение JSON с проверкой schema_version; при любой ошибке — пустой словарь (дефолты).
static func _read_json(fname: String) -> Dictionary:
	var path := DIR + fname
	if not FileAccess.file_exists(path):
		push_warning("Balance: %s не найден — дефолты" % fname)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (parsed is Dictionary):
		push_warning("Balance: %s не парсится — дефолты" % fname)
		return {}
	var d: Dictionary = parsed
	if int(d.get("schema_version", 0)) != SCHEMA_VERSION:
		push_warning("Balance: %s schema_version != %d — дефолты" % [fname, SCHEMA_VERSION])
		return {}
	return d


static func _is_num(v: Variant) -> bool:
	return v is float or v is int


# Числовое поле с границами; невалидное значение -> дефолт + warning.
static func _num(e: Dictionary, key: String, def: float, lo: float, hi: float) -> float:
	if not e.has(key):
		return def
	var v = e[key]
	if _is_num(v) and float(v) >= lo and float(v) <= hi:
		return float(v)
	push_warning("Balance: поле %s=%s невалидно — дефолт %s" % [key, str(v), str(def)])
	return def


# Пара [min, max] для диапазонов; невалидная -> дефолт.
static func _range_pair(e: Dictionary, key: String, def: Array) -> Array:
	if not e.has(key):
		return def
	var v = e[key]
	if v is Array and v.size() == 2 and _is_num(v[0]) and _is_num(v[1]) and float(v[0]) >= 0.0 and float(v[0]) <= float(v[1]):
		return [float(v[0]), float(v[1])]
	push_warning("Balance: диапазон %s=%s невалиден — дефолт" % [key, str(v)])
	return def
