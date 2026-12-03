extends SceneTree
# Высота юнита (_ground) обязана совпадать с плоскостью треугольника РЕАЛЬНОГО
# меша рельефа (build_terrain_mesh), иначе юниты тонут/висят и дёргаются на склонах.

func tri_h(a: Vector3, b: Vector3, c: Vector3, p: Vector2) -> float:
	var v0 := Vector2(b.x - a.x, b.z - a.z)
	var v1 := Vector2(c.x - a.x, c.z - a.z)
	var v2 := p - Vector2(a.x, a.z)
	var d := v0.x * v1.y - v1.x * v0.y
	if absf(d) < 1e-9:
		return NAN
	var u := (v2.x * v1.y - v1.x * v2.y) / d
	var v := (v0.x * v2.y - v2.x * v0.y) / d
	if u < -1e-6 or v < -1e-6 or u + v > 1.0 + 1e-6:
		return NAN
	return a.y + u * (b.y - a.y) + v * (c.y - a.y)


func _init() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var worst := 0.0
	for biome in [PlanetSurface.Biome.LAND, PlanetSurface.Biome.SHORE, PlanetSurface.Biome.RUIN]:
		for s in [1, 42, 1234]:
			var m := GameMap.new()
			m.generate(s, biome)
			var mesh := m.build_terrain_mesh()
			var verts: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			var r := HordeRenderer.new()
			r.map = m
			var qw := GameMap.N / GameMap.MESH_STRIDE
			for k in 300:
				var p := Vector2(rng.randf_range(-GameMap.HALF + 2, GameMap.HALF - 2),
					rng.randf_range(-GameMap.HALF + 2, GameMap.HALF - 2))
				var qx := clampi(int(floor((p.x + GameMap.HALF) / GameMap.CELL / GameMap.MESH_STRIDE)), 0, qw - 1)
				var qy := clampi(int(floor((p.y + GameMap.HALF) / GameMap.CELL / GameMap.MESH_STRIDE)), 0, qw - 1)
				var base := (qy * qw + qx) * 6
				var h := tri_h(verts[base], verts[base + 1], verts[base + 2], p)
				if is_nan(h):
					h = tri_h(verts[base + 3], verts[base + 4], verts[base + 5], p)
				assert(not is_nan(h))
				var err := absf(r._ground(p) - 0.05 - h)
				worst = maxf(worst, err)
			r.free()
	print("max ground error: %.6f" % worst)
	assert(worst < 1e-3)
	print("GROUND TESTS OK")
	quit(0)
