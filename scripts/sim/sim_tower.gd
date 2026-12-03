class_name SimTower
extends RefCounted

var def: TowerDef
var pos := Vector2.ZERO
var cd: float = 0.0
var level: int = 1
var priority: int = 0


func _init(d: TowerDef, p: Vector2) -> void:
	def = d
	pos = p
