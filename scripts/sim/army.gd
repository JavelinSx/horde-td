class_name Army
extends RefCounted

var id: int = 0
var unit_type: int = 0
var template: int = Formation.Template.LINE
var anchor := Vector2.ZERO
var facing: float = 0.0
var spacing: float = 1.3
var speed: float = 6.0
var color := Color(0.3, 0.55, 0.95)
var unit_count: int = 0
var slots := PackedVector2Array()

var _extent: float = 2.0


func rebuild() -> void:
	spacing = clampf(1.3 * sqrt(60.0 / maxf(60.0, float(unit_count))), 0.5, 1.3)
	slots = Formation.slots(template, unit_count, spacing)
	_extent = 2.0
	for p in slots:
		_extent = maxf(_extent, p.length() + 1.5)


func set_count(n: int) -> void:
	unit_count = maxi(0, n)
	rebuild()


func set_template(t: int) -> void:
	template = t
	rebuild()


func slot_world(i: int) -> Vector2:
	return anchor + slots[i].rotated(facing)


func extent() -> float:
	return _extent
