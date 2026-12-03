# Клетка-гекс планеты: владелец, гарнизон, экономика, структуры и башни.
# Данные принадлежат StrategyCore; бой читает/меняет их через Battle,
# позиции ресурсов/аванпостов кэшируются здесь после первой генерации карты.
class_name Cell
extends RefCounted

var id: int = 0
var coord := Vector2i.ZERO
var neighbor_ids := PackedInt32Array()
var map_seed: int = 0
var biome: int = PlanetSurface.Biome.LAND
var owner: int = -1
var garrison: Dictionary = {}
var hire_queue: Array = []
var transfer_in: Array = []
var income: float = 1.0
var ore_type: String = ""
var ore_income: float = 0.5
var structures: Array[CellStructure] = []
var towers: Array[SimTower] = []
var resource_types: Array[String] = []
var resource_pos: Array[Vector2] = []
var outpost_pos: Array[Vector2] = []
var outpost_garrison: Array[int] = []
var battle: Battle


# Суммарные защитники-нейтралы на аванпостах (до захвата клетки фракцией).
func standing_garrison() -> int:
	var s := 0
	for g in outpost_garrison:
		s += g
	return s


func garrison_total() -> int:
	var s := 0
	for v in garrison.values():
		s += int(v)
	return s


# Лимит гарнизона: база из Balance (economy.json, дефолт 150) + бонусы построек (cap_add * уровень).
func garrison_cap() -> int:
	Balance.ensure_loaded()
	var cap := int(Balance.economy["garrison_cap"])
	for st in structures:
		for b in st.buildings:
			if b.ready():
				cap += b.def.cap_add * b.level
	return cap


# XP (ксенофосфат) в секунду: базовый доход клетки + постройки.
func income_gold() -> float:
	var v := income
	for st in structures:
		for b in st.buildings:
			if b.ready():
				v += b.def.income_gold * b.level
	return v


func income_ore() -> float:
	return ore_income


# Соседство по рёбрам сферической сетки (заполняется ядром из SphereGrid).
func is_adjacent(other: Cell) -> bool:
	return other != null and neighbor_ids.has(other.id)


func has_fortress() -> bool:
	for s in structures:
		if s.kind == CellStructure.Kind.FORTRESS:
			return true
	return false
