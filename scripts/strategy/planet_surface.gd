# Биомы планеты из 3D-шума (вся сфера покрыта гексами SphereGrid, поэтому
# 2D-сетка «шапки» и аксиальная проекция больше не нужны). Используют StrategyCore
# (биомы клеток), overworld (цвет сферы/деталь) и GameMap (пресеты рельефа).
class_name PlanetSurface
extends RefCounted

enum Biome { OCEAN, SHORE, LAND, RUIN }

const MAX_OCEAN_CLUSTER := 3
const NAMES := ["океан (необитаем)", "побережье", "земля", "руины"]

var land3 := FastNoiseLite.new()
var ruin3 := FastNoiseLite.new()


func _init(game_seed: int) -> void:
	land3.seed = game_seed
	land3.frequency = 1.6
	land3.fractal_octaves = 3
	ruin3.seed = game_seed + 101
	ruin3.frequency = 2.2


# Пороги биомов для 3D-шума: океан редкий (кластеры дополнительно урезаются ядром).
static func biome_from_values(v: float, r: float) -> int:
	if v <= -0.25:
		return Biome.OCEAN
	if r > 0.5:
		return Biome.RUIN
	if v < -0.05:
		return Biome.SHORE
	return Biome.LAND


func biome_at_dir(dir: Vector3) -> int:
	return biome_from_values(land3.get_noise_3d(dir.x, dir.y, dir.z), ruin3.get_noise_3d(dir.x, dir.y, dir.z))


func noise_at_dir(dir: Vector3) -> float:
	return land3.get_noise_3d(dir.x, dir.y, dir.z)
