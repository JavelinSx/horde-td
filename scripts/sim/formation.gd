class_name Formation
extends RefCounted

enum Template { LINE, WEDGE, SQUARE, CIRCLE, COLUMN }

const NAMES: PackedStringArray = ["Линия", "Клин", "Каре", "Круг", "Колонна"]


static func slots(template: int, count: int, spacing: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(count)
	match template:
		Template.LINE:
			_fill_grid(out, count, clampi(ceili(count / 3.0), 1, 100), spacing)
		Template.COLUMN:
			_fill_grid(out, count, maxi(3, ceili(count / 100.0)), spacing)
		Template.SQUARE:
			_fill_grid(out, count, maxi(1, ceili(sqrt(float(count)))), spacing)
		Template.WEDGE:
			var idx := 0
			var row := 0
			while idx < count:
				var in_row := mini(2 * row + 1, count - idx)
				for k in in_row:
					out[idx] = Vector2((k - (in_row - 1) * 0.5) * spacing, row * spacing * 0.9)
					idx += 1
				row += 1
			var center := Vector2.ZERO
			for p in out:
				center += p
			if count > 0:
				center /= count
				for i in count:
					out[i] -= center
		Template.CIRCLE:
			var idx := 0
			if count > 0:
				out[0] = Vector2.ZERO
				idx = 1
			var ring := 1
			while idx < count:
				var radius := ring * spacing
				var cap := maxi(1, int(TAU * radius / spacing))
				var placed := 0
				while idx < count and placed < cap:
					var ang := TAU * placed / cap
					out[idx] = Vector2(sin(ang), -cos(ang)) * radius
					idx += 1
					placed += 1
				ring += 1
	return out


static func _fill_grid(out: PackedVector2Array, count: int, per_rank: int, spacing: float) -> void:
	var ranks := ceili(float(count) / per_rank)
	for i in count:
		var rank := i / per_rank
		var file := i % per_rank
		var in_rank := mini(per_rank, count - rank * per_rank)
		out[i] = Vector2((file - (in_rank - 1) * 0.5) * spacing, (rank - (ranks - 1) * 0.5) * spacing)
