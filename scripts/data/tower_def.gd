# Определение башни. Дефолты = прежнее поведение; тюнинги из data/balance/towers.json
# через autoload Balance. hp/melee_capacity/footprint — задел под squad-механику
# (docs/squad_flow_design.md), в текущей симуляции не используются.
class_name TowerDef
extends Resource

@export var id: String = ""
@export var display_name: String = ""
@export var cost_gold: int = 80
@export var cost_ore: int = 0
@export var attack_range: float = 18.0
@export var dmg: float = 6.0
@export var cd: float = 0.8
@export var splash: float = 0.0
@export var max_level: int = 3
@export var hp: float = 100.0
@export var melee_capacity: int = 20
@export var footprint: float = 2.0
