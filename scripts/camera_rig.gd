# Камера боя: орбитальный риг вокруг точки на земле (панорама/поворот/зум).
# WASD/стрелки — панорама, Q/E — поворот, колесо — зум; перетаскивание мышью
# приходит из main.gd через pan_pixels. Границы арены ограничивают позицию рига.
extends Node3D

@export var pan_speed: float = 28.0
@export var rotate_speed: float = 70.0
@export var min_dist: float = 20.0
@export var max_dist: float = 200.0
@export var arena_limit: float = 430.0

var _dist: float = 55.0
var _yaw: float = 0.0
var _sweep_t: float = 0.0
# Пролёт stress-LOD: три ступени (ближняя модель / средняя / билборды) с
# удержанием и плавными переходами; иначе камера висит и меряется один бакет.
const SWEEP_NEAR_D := 14.0
const SWEEP_MID_D := 45.0
const SWEEP_FAR_D := 130.0
# Дискретный зум боя (решение пользователя): один тик колеса = переход между
# стадиями состава войск (представители / группы / гигант), без промежуточных
# дистанций. Те же дистанции, что и у стресс-пролёта.
const ZOOM_STAGES := [14.0, 45.0, 130.0]
var _stage: int = 1
# Текущая ступень пролёта (0/1/2) для load_monitor; -1 вне пролёта.
var sweep_phase: int = -1
# Стадия состава войск (0/1/2): представители / группы / гигант; сим и рендер
# читают её через main. Выводится из дистанции, включая стресс-пролёт.
var stage: int = 1


func dist() -> float:
	return _dist


# Внешняя установка дистанции (анимация вылета в облака при выходе из гекса).
func set_dist(d: float) -> void:
	_dist = d
	_update_camera()
# LOD клетки (0 = диорама, 1 = top-down + билборды); читает HordeRenderer через main.
var lod: int = 0

@onready var _cam: Camera3D = $Camera3D


func _ready() -> void:
	add_to_group("camera_rig")
	if Game.debug_dist > 0.0:
		_dist = clampf(Game.debug_dist, min_dist, max_dist)
	else:
		_dist = ZOOM_STAGES[_stage]
	_update_camera()


# Панорама относительно ориентации камеры; скорость масштабируется зумом (_dist/55).
func _process(delta: float) -> void:
	# Пролёт и без --stress-lod: лестница FPS должна меряться одной траекторией
	# (без LOD force_detail держит все модели в ближнем бакете на всех ступенях).
	if Game.stress_models > 0 and not Game.stress_live:
		_sweep_t += delta
		var t := clampf(_sweep_t / maxf(Game.load_secs, 1.0), 0.0, 1.0)
		# В отчёт — только чистые удержания; переходы (-1) исключаются.
		sweep_phase = 0 if t < 0.29 else (1 if t >= 0.375 and t < 0.625 else (2 if t >= 0.71 else -1))
		_dist = _sweep_dist(t)
		_update_camera()
		return
	var move := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		move.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		move.y += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		move.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		move.x += 1.0
	if move != Vector2.ZERO:
		move = move.normalized()
		var fwd := -_cam.global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized()
		var right := _cam.global_transform.basis.x
		right.y = 0.0
		right = right.normalized()
		var speed := pan_speed * (_dist / 55.0)
		global_position += (right * move.x + fwd * -move.y) * speed * delta
		global_position.x = clampf(global_position.x, -arena_limit, arena_limit)
		global_position.z = clampf(global_position.z, -arena_limit, arena_limit)
	var rotated := false
	if Input.is_physical_key_pressed(KEY_Q):
		_yaw += deg_to_rad(rotate_speed) * delta
		rotated = true
	if Input.is_physical_key_pressed(KEY_E):
		_yaw -= deg_to_rad(rotate_speed) * delta
		rotated = true
	if rotated:
		_update_camera()


# Панорама перетаскиванием: пиксели -> мировые единицы пропорционально дистанции зума.
func pan_pixels(d: Vector2) -> void:
	var k := _dist * 0.0016
	var fwd := -_cam.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := _cam.global_transform.basis.x
	right.y = 0.0
	right = right.normalized()
	global_position += (-right * d.x + fwd * d.y) * k
	global_position.x = clampf(global_position.x, -arena_limit, arena_limit)
	global_position.z = clampf(global_position.z, -arena_limit, arena_limit)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		# Мультипликативный зум (как в надмирье): широкий диапазон 20..200 за разумное число щелчков.
		if mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_stage = maxi(0, _stage - 1)
			_dist = ZOOM_STAGES[_stage]
			_update_camera()
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_stage = mini(ZOOM_STAGES.size() - 1, _stage + 1)
			_dist = ZOOM_STAGES[_stage]
			_update_camera()


# Профиль пролёта: удержание каждой ступени ~треть окна, переходы smoothstep.
func _sweep_dist(t: float) -> float:
	if t < 0.29:
		return SWEEP_NEAR_D
	if t < 0.375:
		return lerpf(SWEEP_NEAR_D, SWEEP_MID_D, _smooth((t - 0.29) / 0.085))
	if t < 0.625:
		return SWEEP_MID_D
	if t < 0.71:
		return lerpf(SWEEP_MID_D, SWEEP_FAR_D, _smooth((t - 0.625) / 0.085))
	return SWEEP_FAR_D


func _smooth(u: float) -> float:
	return u * u * (3.0 - 2.0 * u)


# Позиция камеры из pitch/yaw/дистанции; смотрит в точку рига на земле.
# Наклон и LOD-уровень зависят от зума (пороги с гистерезисом — scripts/lod.gd).
func _update_camera() -> void:
	stage = 0 if _dist < 30.0 else (1 if _dist < 90.0 else 2)
	lod = Lod.battle_level(_dist, lod)
	var pitch := deg_to_rad(Lod.battle_pitch(_dist))
	var offset := Vector3(0.0, sin(pitch) * _dist, cos(pitch) * _dist)
	offset = offset.rotated(Vector3.UP, _yaw)
	_cam.position = offset
	_cam.look_at(global_position, Vector3.UP)
