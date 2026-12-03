# Определение типа юнита. Дефолты = прежнее поведение; тюнинги приходят из data/balance/units.json
# через autoload Balance (оверрайды применяются к этим же .tres-инстансам при старте).
class_name UnitDef
extends Resource

@export var id: String = ""
@export var display_name: String = ""
# Расовый ростер (data/balance/races.json): race != "" -> юнит новой расы,
# рендерится кубом-плейсхолдером; role = ролевой ключ из docs/uml/race_<race>.mmd.
@export var race: String = ""
@export var role: String = ""
@export var hp: float = 60.0
@export var dmg: float = 8.0
@export var speed: float = 6.0
@export var attack_range: float = 0.0
@export var attack_cd: float = 0.9
@export var cost_gold: int = 10
@export var hire_time: float = 2.0
@export var counter_class: int = 0
@export var siege: bool = false
# Явные тюнинги (T1): хитбокс = базовый размер юнита (прежний BASE_SIZE),
# агро/сепарация -1 = авто (агро по команде 9/7, сепарация из размера * sep_radius_factor).
@export var hitbox_radius: float = 0.9
@export var aggro_radius: float = -1.0
@export var separation_radius: float = -1.0
# Визуальный размер и параметры снарядов — данные для рендера/будущих механик.
@export var size: float = 0.9
@export var projectile_speed: float = 30.0
@export var splash_radius: float = 0.0
