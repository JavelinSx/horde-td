class_name CellStructure
extends RefCounted

enum Kind { OUTPOST, FORTRESS }

var kind: int = Kind.OUTPOST
var hp: float = 80.0
var max_hp: float = 80.0
var owner: int = -1
var ruined: bool = false
var buildings: Array[Building] = []


func slots() -> int:
	return 6 if kind == Kind.FORTRESS else 3


func find_building(id: String) -> Building:
	for b in buildings:
		if b.def.id == id:
			return b
	return null


func _init(k: int = Kind.OUTPOST, o: int = -1) -> void:
	kind = k
	owner = o
	max_hp = 200.0 if k == Kind.FORTRESS else 40.0
	hp = max_hp
