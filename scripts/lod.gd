# LOD-полосы игры (обоснование порогов — docs/lod_design.md):
#   LOD2 — масштаб планеты (надмирье): лёгкие 2D-маркеры групп войск;
#   LOD1 — вид сверху внутри гекса (среднее отдаление): упрощённые юниты-билборды;
#   LOD0 — почти максимальное приближение: полная 3D-диорама с фигурками.
# Переходы между видами — кнопками (решение пользователя); внутри вида клетки
# LOD0<->LOD1 переключается зумом с гистерезисом, чтобы не дёргалось на пороге.
class_name Lod
extends RefCounted

const PLANET_MIN_DIST := 260.0
const PLANET_MAX_DIST := 700.0
const BATTLE_MIN_DIST := 20.0
const BATTLE_MAX_DIST := 200.0
# Порог LOD1 по экранному размеру юнита (~14 px при 1080p/fov50), а не «70%»:
# анализ SupCom/TA показывает, что фигурки читаются до ~12-16 px, дальше — каша.
const LOD1_ENTER_DIST := 105.0
const LOD1_EXIT_DIST := 90.0
const LOD0_PITCH := 50.0
const LOD1_PITCH := 89.0
# Потолок представителей в кадре на ближнем зуме (решение пользователя 2026-11-29):
# если N/step больше 2000, main.gd сам повышает шаг группировки.
const MAX_NEAR_REPR := 2000


# Уровень клетки с гистерезисом: вход в LOD1 на 105, возврат в LOD0 на 90.
static func battle_level(dist: float, current: int) -> int:
	if current <= 0:
		return 1 if dist >= LOD1_ENTER_DIST else 0
	return 0 if dist <= LOD1_EXIT_DIST else 1


# Плавный наклон камеры 50°->89° в полосе гистерезиса (top-down в LOD1).
static func battle_pitch(dist: float) -> float:
	var t := clampf((dist - LOD1_EXIT_DIST) / (LOD1_ENTER_DIST - LOD1_EXIT_DIST), 0.0, 1.0)
	return lerpf(LOD0_PITCH, LOD1_PITCH, t)


# Нормированный зум клетки 0..1 (для HUD/отладки).
static func battle_zoom_t(dist: float) -> float:
	return clampf((dist - BATTLE_MIN_DIST) / (BATTLE_MAX_DIST - BATTLE_MIN_DIST), 0.0, 1.0)


# Масштаб гиганта войска: от числа юнитов, пол и потолок ×20.
# Опорные точки: 10 → ×5, 100 → ×6, 1000 → ×10; ×3 на десятке оказался
# нечитаемой точкой на dist 130 (калибровка скриншотами 2026-11-28).
static func army_scale(n: int) -> float:
	var t := log(maxf(float(n), 1.0)) / log(10.0)
	if t <= 1.0:
		return lerpf(2.0, 5.0, t)
	if t <= 2.0:
		return lerpf(5.0, 6.0, t - 1.0)
	if t <= 3.0:
		return lerpf(6.0, 10.0, t - 2.0)
	return minf(20.0, lerpf(10.0, 20.0, (t - 3.0) / 0.78))
