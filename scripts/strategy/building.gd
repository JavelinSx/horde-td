class_name Building
extends RefCounted

var def: BuildingDef
var level: int = 1
var build_left: float = 0.0


func _init(d: BuildingDef, time: float) -> void:
	def = d
	build_left = time


func ready() -> bool:
	return build_left <= 0.0
