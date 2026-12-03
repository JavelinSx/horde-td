class_name Faction
extends RefCounted

var id: int = 0
var country: String = ""
var color := Color.WHITE
var is_player: bool = false
var gold: float = 200.0
var ores: Dictionary = {}
var res_focus: String = ""
var res_next: String = ""
var focus: String = ""
var dev: int = 0
var eliminated: bool = false
var relations: Dictionary = {}


func relation_to(other: int) -> String:
	return relations.get(other, "peace")


func set_relation(other: int, status: String) -> void:
	relations[other] = status
