# T3: агрегатор runs.jsonl -> self-contained HTML-отчёт (inline SVG, без внешних зависимостей).
# Секции: кривая сложности (win-prob по волнам, 50% = «со второй попытки»),
# теплокарта волна×тип, урон по типам и волнам, время/потери по стратегиям,
# панель стабильности (данные T6: tools/out/diagnostics.jsonl, если есть).
# Запуск: Godot --headless --path . --script res://tools/report/make_report.gd
extends SceneTree

const RUNS_PATH := "res://tools/out/runs.jsonl"
const DIAG_PATH := "res://tools/out/diagnostics.jsonl"
const OUT_PATH := "res://tools/out/report.html"

const VARIANT_COLORS := ["#1565c0", "#2e7d32", "#ef6c00", "#6a1b9a", "#00838f", "#ad1457"]
const STRATEGY_COLORS := {"eco": "#7cb342", "std": "#1e88e5", "allin": "#e53935"}
const STRATEGY_LABELS := {"eco": "eco (эконом)", "std": "std (стандарт)", "allin": "allin (всё)"}


func _init() -> void:
	var runs := _read_runs()
	if runs.is_empty():
		printerr("нет валидных прогонов в ", RUNS_PATH, " — сначала run_batch.gd")
		quit(1)
		return
	var variants: Array[String] = []
	var strategies: Array[String] = []
	for r in runs:
		if variants.find(r["variant"]) < 0:
			variants.append(r["variant"])
		if strategies.find(r["strategy"]) < 0:
			strategies.append(r["strategy"])

	var html := _html_head(runs, variants, strategies)
	html += _section_summary(runs, variants, strategies)
	html += _section_difficulty(runs, variants)
	html += _section_heatmap(runs, variants)
	html += _section_damage_type(runs, variants)
	html += _section_damage_wave(runs, variants)
	html += _section_strategy(runs, variants, strategies)
	html += _section_stability()
	html += _section_runs(runs)
	html += "</main><footer>Horde TD balance report (T3) · схема runs.jsonl v1 · графики inline SVG, внешних зависимостей нет</footer></body></html>\n"

	DirAccess.make_dir_recursive_absolute("res://tools/out")
	var fa := FileAccess.open(OUT_PATH, FileAccess.WRITE)
	if fa == null:
		printerr("не удалось записать ", OUT_PATH)
		quit(1)
		return
	fa.store_string(html)
	fa.close()
	print("REPORT: %d прогонов, %d вариантов, %d стратегий -> %s (%d байт)" % [
		runs.size(), variants.size(), strategies.size(), OUT_PATH, html.length()])
	quit(0)


# --- чтение данных ---

func _read_runs() -> Array:
	var out := []
	if not FileAccess.file_exists(RUNS_PATH):
		return out
	var fa := FileAccess.open(RUNS_PATH, FileAccess.READ)
	while not fa.eof_reached():
		var line := fa.get_line().strip_edges()
		if line.is_empty():
			continue
		var p = JSON.parse_string(line)
		if p is Dictionary and not p.has("error") and p.has("variant"):
			out.append(p)
	fa.close()
	return out


func _runs_of(runs: Array, variant: String, strategy: String = "") -> Array:
	var out := []
	for r in runs:
		if r["variant"] == variant and (strategy.is_empty() or r["strategy"] == strategy):
			out.append(r)
	return out


func _mean(runs: Array, key: String) -> float:
	if runs.is_empty():
		return 0.0
	var s := 0.0
	for r in runs:
		s += float(r[key])
	return s / runs.size()


func _winrate(runs: Array) -> float:
	if runs.is_empty():
		return 0.0
	var w := 0
	for r in runs:
		if r["win"]:
			w += 1
	return float(w) / runs.size()


func _sum_dict(d: Dictionary) -> float:
	var s := 0.0
	for v in d.values():
		s += float(v)
	return s


func _losses1(r: Dictionary) -> int:
	var s := 0
	for v in r["losses"]["1"].values():
		s += int(v)
	return s


func _vcolor(variants: Array, v: String) -> String:
	return VARIANT_COLORS[variants.find(v) % VARIANT_COLORS.size()]


# --- HTML каркас ---

func _html_head(runs: Array, variants: Array, strategies: Array) -> String:
	var seeds: Array[int] = []
	for r in runs:
		seeds.append(int(r["seed"]))
	seeds.sort()
	var h := "<!DOCTYPE html><html lang=\"ru\"><head><meta charset=\"utf-8\">"
	h += "<title>Horde TD — отчёт по балансу</title><style>"
	h += "body{font-family:Segoe UI,Arial,sans-serif;background:#f2f2ee;color:#222;margin:0}"
	h += "main{max-width:1240px;margin:0 auto;padding:16px}"
	h += "header{background:#1c2733;color:#eee;padding:18px 24px}"
	h += "header h1{margin:0 0 6px;font-size:22px}header .meta{font-size:13px;color:#9fb3c8}"
	h += "nav{margin:12px 0;font-size:14px}nav a{margin-right:14px;color:#1565c0}"
	h += "section{background:#fff;border:1px solid #ddd;border-radius:8px;padding:14px 18px;margin:14px 0}"
	h += "h2{font-size:18px;margin:4px 0 10px}h3{font-size:14px;margin:12px 0 4px}"
	h += ".grid{display:grid;grid-template-columns:1fr 1fr;gap:14px}"
	h += ".note{font-size:12px;color:#666;margin:6px 0}"
	h += "table{border-collapse:collapse;font-size:13px;margin:8px 0}"
	h += "th,td{border:1px solid #ccc;padding:3px 8px;text-align:right}"
	h += "th{background:#eef1f4}td:first-child,th:first-child{text-align:left}"
	h += ".win{color:#2e7d32;font-weight:bold}.loss{color:#c62828;font-weight:bold}"
	h += "pre{background:#f6f8fa;border:1px solid #ddd;padding:8px;font-size:12px;overflow-x:auto}"
	h += "footer{font-size:12px;color:#777;text-align:center;padding:14px}"
	h += ".placeholder{border:1px dashed #aaa;border-radius:6px;padding:14px;color:#666;font-size:13px}"
	h += "</style></head><body>"
	h += "<header><h1>Horde TD — отчёт по балансу (T3)</h1>"
	h += "<div class=\"meta\">%d прогонов · варианты: %s · стратегии: %s · сиды %d..%d · %s</div></header><main>" % [
		runs.size(), ", ".join(variants), ", ".join(strategies),
		seeds[0], seeds[seeds.size() - 1], Time.get_datetime_string_from_system()]
	h += "<nav><a href=\"#summary\">Сводка</a><a href=\"#difficulty\">Кривая сложности</a>"
	h += "<a href=\"#heatmap\">Теплокарта</a><a href=\"#damage-type\">Урон по типам</a>"
	h += "<a href=\"#damage-wave\">Урон по волнам</a><a href=\"#strategy\">Стратегии</a>"
	h += "<a href=\"#stability\">Стабильность</a><a href=\"#runs\">Прогоны</a></nav>"
	return h


func _section_summary(runs: Array, variants: Array, strategies: Array) -> String:
	var h := "<section id=\"summary\"><h2>Сводка: вариант × стратегия</h2>"
	h += "<table><tr><th>вариант</th><th>стратегия</th><th>прогонов</th><th>побед</th><th>время, с</th><th>потери атаки</th><th>урон нанесён</th><th>урон получен</th><th>config</th></tr>"
	for v in variants:
		for s in strategies:
			var rs := _runs_of(runs, v, s)
			if rs.is_empty():
				continue
			h += "<tr><td>%s</td><td>%s</td><td>%d</td><td>%d%%</td><td>%.1f</td><td>%.1f</td><td>%.0f</td><td>%.0f</td><td>%s</td></tr>" % [
				v, s, rs.size(), int(round(_winrate(rs) * 100.0)), _mean(rs, "time"),
				_mean_losses(rs), _mean_dealt1(rs), _mean_taken1(rs), str(rs[0]["config_hash"])]
	h += "</table><div class=\"note\">base = текущие конфиги (таймер-спавн); waves = расписание волн; waves_def+ = HP защитников ×1.3; waves_att- = урон атаки ×0.8. Стратегии: eco/std/allin — доля выделенных сил.</div></section>"
	return h


func _mean_losses(rs: Array) -> float:
	var s := 0.0
	for r in rs:
		s += _losses1(r)
	return s / maxi(1, rs.size())


func _mean_dealt1(rs: Array) -> float:
	var s := 0.0
	for r in rs:
		s += float(r["dealt"]["1"])
	return s / maxi(1, rs.size())


func _mean_taken1(rs: Array) -> float:
	var s := 0.0
	for r in rs:
		s += _sum_dict(r["taken"]["1"])
	return s / maxi(1, rs.size())


# --- кривая сложности: win-prob по волнам (среди дошедших до волны k) ---

func _section_difficulty(runs: Array, variants: Array) -> String:
	var h := "<section id=\"difficulty\"><h2>Кривая сложности: вероятность победы по волнам</h2>"
	h += "<div class=\"note\">Точка k = доля побед среди прогонов, дошедших до волны k (волна отспавнилась). Пунктир 50% ≈ «со второй попытки». Для base (таймер-спавн) ось = батчи спавна.</div>"
	var maxw := 0
	for r in runs:
		maxw = maxi(maxw, int(r["waves_spawned"]))
	if maxw == 0:
		return h + "<div class=\"placeholder\">Нет данных о волнах.</div></section>"
	var xlabels: Array[String] = []
	for k in maxw:
		xlabels.append("В%d" % (k + 1))
	var series := []
	for v in variants:
		var rs := _runs_of(runs, v)
		var vals := []
		for k in maxw:
			var reached := 0
			var wins := 0
			for r in rs:
				if int(r["waves_spawned"]) > k:
					reached += 1
					if r["win"]:
						wins += 1
			vals.append(float(wins) / reached if reached > 0 else NAN)
		series.append({"name": v, "color": _vcolor(variants, v), "vals": vals})
	h += _svg_line(xlabels, series, 1160, 320, 1.0, 0.5)
	h += "<table><tr><th>вариант</th><th>побед всего</th>"
	for k in maxw:
		h += "<th>В%d: дошло/побед</th>" % (k + 1)
	h += "</tr>"
	for v in variants:
		var rs := _runs_of(runs, v)
		h += "<tr><td>%s</td><td>%d%%</td>" % [v, int(round(_winrate(rs) * 100.0))]
		for k in maxw:
			var reached := 0
			var wins := 0
			for r in rs:
				if int(r["waves_spawned"]) > k:
					reached += 1
					if r["win"]:
						wins += 1
			h += "<td>%d/%d</td>" % [reached, wins]
		h += "</tr>"
	h += "</table></section>"
	return h


# --- теплокарта волна × тип: полученный урон на одного spawned-юнита ---

func _section_heatmap(runs: Array, variants: Array) -> String:
	var h := "<section id=\"heatmap\"><h2>Теплокарта: волна × тип врага</h2>"
	h += "<div class=\"note\">Значение = средний урон, полученный юнитами типа в окне волны, на одного заспавненного юнита волны (избыточный урон/сложность). Зелёный = легко, красный = тяжело; серый = нет данных.</div><div class=\"grid\">"
	for v in variants:
		var rs := _runs_of(runs, v)
		var rows_n := 0
		var cols: Array[String] = []
		for r in rs:
			rows_n = maxi(rows_n, r["buckets"].size())
			for b in r["buckets"]:
				for tid: String in b["taken_by_type"]:
					if cols.find(tid) < 0:
						cols.append(tid)
		cols.sort()
		if rows_n == 0 or cols.is_empty():
			continue
		var rows: Array[String] = []
		for k in rows_n:
			rows.append("В%d" % (k + 1))
		var mat := []
		var maxv := 0.0
		for k in rows_n:
			var row := []
			for tid in cols:
				var s := 0.0
				var n := 0
				for r in rs:
					if k >= r["buckets"].size():
						continue
					var b: Dictionary = r["buckets"][k]
					if int(b["spawned"]) <= 0:
						continue
					s += float(b["taken_by_type"].get(tid, 0.0)) / int(b["spawned"])
					n += 1
				var val := s / n if n > 0 else NAN
				row.append(val)
				if not is_nan(val):
					maxv = maxf(maxv, val)
			mat.append(row)
		h += "<div><h3>%s</h3>%s</div>" % [v, _svg_heatmap(rows, cols, mat, 560, 60 + rows_n * 34, maxv)]
	h += "</div></section>"
	return h


# --- урон по типам (полученный, среднее на прогон) ---

func _section_damage_type(runs: Array, variants: Array) -> String:
	var h := "<section id=\"damage-type\"><h2>Урон по типам юнитов</h2>"
	h += "<div class=\"note\">Средний полученный урон за прогон: защита (команда 0) и атака (команда 1). Урон нанесён атакой = урон защите + структуры + замок (см. сводку).</div><div class=\"grid\">"
	for v in variants:
		var rs := _runs_of(runs, v)
		var cols: Array[String] = []
		for r in rs:
			for tid: String in r["taken"]["0"]:
				if cols.find(tid) < 0:
					cols.append(tid)
			for tid: String in r["taken"]["1"]:
				if cols.find(tid) < 0:
					cols.append(tid)
		cols.sort()
		if cols.is_empty():
			continue
		var s0 := []
		var s1 := []
		for tid in cols:
			var a := 0.0
			var d := 0.0
			for r in rs:
				a += float(r["taken"]["0"].get(tid, 0.0))
				d += float(r["taken"]["1"].get(tid, 0.0))
			s0.append(a / rs.size())
			s1.append(d / rs.size())
		var series := [
			{"name": "защита (получено)", "color": "#607d8b", "vals": s0},
			{"name": "атака (получено)", "color": "#e53935", "vals": s1},
		]
		h += "<div><h3>%s</h3>%s</div>" % [v, _svg_bars(cols, series, 560, 280)]
	h += "</div></section>"
	return h


# --- урон по волнам: нанесён атакой / получен всего ---

func _section_damage_wave(runs: Array, variants: Array) -> String:
	var h := "<section id=\"damage-wave\"><h2>Урон по волнам</h2>"
	h += "<div class=\"note\">Среднее на прогон в окне волны: нанесено атакой (включая структуры/замок) и получено юнитами обеих сторон. Для base — батчи таймер-спавна.</div><div class=\"grid\">"
	for v in variants:
		var rs := _runs_of(runs, v)
		var rows_n := 0
		for r in rs:
			rows_n = maxi(rows_n, r["buckets"].size())
		if rows_n == 0:
			continue
		var xlabels: Array[String] = []
		var dealt := []
		var taken := []
		for k in rows_n:
			xlabels.append("В%d" % (k + 1))
			var sd := 0.0
			var st := 0.0
			var n := 0
			for r in rs:
				if k >= r["buckets"].size():
					continue
				sd += float(r["buckets"][k]["dealt"])
				st += float(r["buckets"][k]["taken"])
				n += 1
			dealt.append(sd / n if n > 0 else NAN)
			taken.append(st / n if n > 0 else NAN)
		var series := [
			{"name": "нанесено атакой", "color": "#1565c0", "vals": dealt},
			{"name": "получено (юниты)", "color": "#e53935", "vals": taken},
		]
		var ymax := 1.0
		for x in dealt + taken:
			if not is_nan(x):
				ymax = maxf(ymax, x)
		h += "<div><h3>%s</h3>%s</div>" % [v, _svg_line(xlabels, series, 560, 260, ymax * 1.15)]
	h += "</div></section>"
	return h


# --- время и потери по стратегиям ---

func _section_strategy(runs: Array, variants: Array, strategies: Array) -> String:
	var h := "<section id=\"strategy\"><h2>Время и потери по стратегиям</h2><div class=\"grid\">"
	var time_series := []
	var loss_series := []
	for v in variants:
		var tv := []
		var lv := []
		for s in strategies:
			var rs := _runs_of(runs, v, s)
			tv.append(_mean(rs, "time") if not rs.is_empty() else NAN)
			lv.append(_mean_losses(rs) if not rs.is_empty() else NAN)
		time_series.append({"name": v, "color": _vcolor(variants, v), "vals": tv})
		loss_series.append({"name": v, "color": _vcolor(variants, v), "vals": lv})
	var cats: Array[String] = []
	for s in strategies:
		cats.append(s)
	h += "<div><h3>Среднее время боя, с</h3>%s</div>" % _svg_bars(cats, time_series, 560, 280)
	h += "<div><h3>Средние потери атаки, юнитов</h3>%s</div>" % _svg_bars(cats, loss_series, 560, 280)
	h += "</div></section>"
	return h


# --- панель стабильности (питается T6: diagnostics.jsonl) ---

func _section_stability() -> String:
	var h := "<section id=\"stability\"><h2>Стабильность (T6)</h2>"
	if not FileAccess.file_exists(DIAG_PATH):
		h += "<div class=\"placeholder\">Данных пока нет: T6 (автономная диагностика) ещё не запускался. Ожидается <code>tools/out/diagnostics.jsonl</code> — сэмплы frame/CPU/GPU ms, память, утечки ObjectDB/RID, ошибки скриптов, зависания тика. Панель заполнится автоматически при следующем make_report.</div></section>"
		return h
	var fa := FileAccess.open(DIAG_PATH, FileAccess.READ)
	var lines: Array[String] = []
	while not fa.eof_reached():
		var line := fa.get_line().strip_edges()
		if not line.is_empty():
			lines.append(line)
	fa.close()
	h += "<div class=\"note\">Записей диагностики: %d (последние ниже; агрегация пиков/утечек появится с T6).</div>" % lines.size()
	h += "<pre>"
	for i in range(maxi(0, lines.size() - 6), lines.size()):
		h += _esc(lines[i]) + "\n"
	h += "</pre></section>"
	return h


# --- таблица всех прогонов ---

func _section_runs(runs: Array) -> String:
	var h := "<section id=\"runs\"><h2>Прогоны (runs.jsonl)</h2><table>"
	h += "<tr><th>вариант</th><th>стратегия</th><th>сид</th><th>итог</th><th>время, с</th><th>волн</th><th>нанесено</th><th>получено</th><th>потери</th><th>замок HP</th><th>config</th></tr>"
	for r in runs:
		h += "<tr><td>%s</td><td>%s</td><td>%d</td><td class=\"%s\">%s</td><td>%.1f</td><td>%d/%d</td><td>%.0f</td><td>%.0f</td><td>%d</td><td>%.0f</td><td>%s</td></tr>" % [
			r["variant"], r["strategy"], int(r["seed"]),
			"win" if r["win"] else "loss", "победа" if r["win"] else "поражение",
			float(r["time"]), int(r["waves_spawned"]), int(r["waves_total"]),
			float(r["dealt"]["1"]), _sum_dict(r["taken"]["1"]), _losses1(r),
			float(r["castle_hp"]), r["config_hash"]]
	h += "</table></section>"
	return h


# --- SVG-примитивы (self-contained, без JS) ---

func _svg_line(xlabels: Array, series: Array, w: int, h: int, ymax: float, hline: float = -1.0) -> String:
	var L := 56.0
	var R := 16.0
	var T := 34.0
	var B := 40.0
	var pw := w - L - R
	var ph := h - T - B
	var n := xlabels.size()
	var s := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">" % [w, h, w, h]
	s += "<rect width=\"%d\" height=\"%d\" fill=\"#ffffff\"/>" % [w, h]
	# Сетка и ось Y.
	for g in 5:
		var v := ymax * g / 4.0
		var y := T + ph * (1.0 - v / ymax)
		s += "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#e3e3e3\"/>" % [L, y, L + pw, y]
		s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"11\" fill=\"#666\" text-anchor=\"end\">%.2f</text>" % [L - 6, y + 4, v]
	# Подписи оси X.
	for i in n:
		var x := L + pw * (float(i) + 0.5) / n
		s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"11\" fill=\"#666\" text-anchor=\"middle\">%s</text>" % [x, T + ph + 18, _esc(str(xlabels[i]))]
	# Линия 50% («со второй попытки»).
	if hline >= 0.0:
		var y50 := T + ph * (1.0 - hline / ymax)
		s += "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#c62828\" stroke-dasharray=\"6,4\"/>" % [L, y50, L + pw, y50]
		s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"11\" fill=\"#c62828\">50%% — «со второй попытки»</text>" % [L + 6, y50 - 5]
	# Серии.
	var lx := L
	for se in series:
		var pts := ""
		for i in n:
			var v: float = se["vals"][i]
			if is_nan(v):
				if not pts.is_empty():
					s += "<polyline points=\"%s\" fill=\"none\" stroke=\"%s\" stroke-width=\"2\"/>" % [pts, se["color"]]
					pts = ""
				continue
			var x := L + pw * (float(i) + 0.5) / n
			var y := T + ph * (1.0 - clampf(v / ymax, 0.0, 1.0))
			pts += "%.1f,%.1f " % [x, y]
			s += "<circle cx=\"%.1f\" cy=\"%.1f\" r=\"3\" fill=\"%s\"><title>%s: %.3f</title></circle>" % [x, y, se["color"], _esc(str(se["name"])), v]
		if not pts.is_empty():
			s += "<polyline points=\"%s\" fill=\"none\" stroke=\"%s\" stroke-width=\"2\"/>" % [pts, se["color"]]
		s += "<rect x=\"%.1f\" y=\"10\" width=\"12\" height=\"12\" fill=\"%s\"/>" % [lx, se["color"]]
		s += "<text x=\"%.1f\" y=\"20\" font-size=\"12\" fill=\"#333\">%s</text>" % [lx + 16, _esc(str(se["name"]))]
		lx += 16 + 8.0 * str(se["name"]).length() + 24
	s += "</svg>"
	return s


func _svg_bars(categories: Array, series: Array, w: int, h: int) -> String:
	var L := 56.0
	var R := 16.0
	var T := 34.0
	var B := 40.0
	var pw := w - L - R
	var ph := h - T - B
	var n := categories.size()
	var ymax := 1.0
	for se in series:
		for v in se["vals"]:
			if not is_nan(v):
				ymax = maxf(ymax, float(v))
	ymax *= 1.15
	var s := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">" % [w, h, w, h]
	s += "<rect width=\"%d\" height=\"%d\" fill=\"#ffffff\"/>" % [w, h]
	for g in 5:
		var v := ymax * g / 4.0
		var y := T + ph * (1.0 - v / ymax)
		s += "<line x1=\"%.1f\" y1=\"%.1f\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#e3e3e3\"/>" % [L, y, L + pw, y]
		s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"11\" fill=\"#666\" text-anchor=\"end\">%.0f</text>" % [L - 6, y + 4, v]
	var gw := pw / n
	var bw := gw * 0.7 / series.size()
	for i in n:
		var x0 := L + gw * i + gw * 0.15
		for j in series.size():
			var v: float = series[j]["vals"][i]
			if is_nan(v):
				continue
			var bh := ph * clampf(v / ymax, 0.0, 1.0)
			s += "<rect x=\"%.1f\" y=\"%.1f\" width=\"%.1f\" height=\"%.1f\" fill=\"%s\"><title>%s / %s: %.1f</title></rect>" % [
				x0 + bw * j, T + ph - bh, bw - 2, bh, series[j]["color"],
				_esc(str(categories[i])), _esc(str(series[j]["name"])), v]
		s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"11\" fill=\"#666\" text-anchor=\"middle\">%s</text>" % [L + gw * (i + 0.5), T + ph + 18, _esc(str(categories[i]))]
	var lx := L
	for se in series:
		s += "<rect x=\"%.1f\" y=\"10\" width=\"12\" height=\"12\" fill=\"%s\"/>" % [lx, se["color"]]
		s += "<text x=\"%.1f\" y=\"20\" font-size=\"12\" fill=\"#333\">%s</text>" % [lx + 16, _esc(str(se["name"]))]
		lx += 16 + 8.0 * str(se["name"]).length() + 24
	s += "</svg>"
	return s


func _svg_heatmap(rows: Array, cols: Array, mat: Array, w: int, h: int, maxv: float) -> String:
	var L := 56.0
	var T := 30.0
	var cw := (w - L - 10.0) / cols.size()
	var ch := (h - T - 26.0) / rows.size()
	var s := "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\">" % [w, h, w, h]
	s += "<rect width=\"%d\" height=\"%d\" fill=\"#ffffff\"/>" % [w, h]
	for j in cols.size():
		s += "<text x=\"%.1f\" y=\"20\" font-size=\"11\" fill=\"#333\" text-anchor=\"middle\">%s</text>" % [L + cw * (j + 0.5), _esc(str(cols[j]))]
	for i in rows.size():
		s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"11\" fill=\"#333\" text-anchor=\"end\">%s</text>" % [L - 8, T + ch * (i + 0.5) + 4, _esc(str(rows[i]))]
		for j in cols.size():
			var v: float = mat[i][j]
			var fill := "#9e9e9e"
			var label := "—"
			if not is_nan(v) and maxv > 0.0:
				var c := Color(0.18, 0.49, 0.20).lerp(Color(0.78, 0.16, 0.16), clampf(v / maxv, 0.0, 1.0))
				fill = "#" + c.to_html(false)
				label = "%.1f" % v
			s += "<rect x=\"%.1f\" y=\"%.1f\" width=\"%.1f\" height=\"%.1f\" fill=\"%s\" stroke=\"#fff\"><title>%s × %s: %s</title></rect>" % [
				L + cw * j, T + ch * i, cw - 1, ch - 1, fill,
				_esc(str(rows[i])), _esc(str(cols[j])), label]
			s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"10\" fill=\"#fff\" text-anchor=\"middle\">%s</text>" % [L + cw * (j + 0.5), T + ch * (i + 0.5) + 3, label]
	# Легенда: шкала 0..max.
	var ly := h - 16.0
	for g in 10:
		var c := Color(0.18, 0.49, 0.20).lerp(Color(0.78, 0.16, 0.16), float(g) / 9.0)
		s += "<rect x=\"%.1f\" y=\"%.1f\" width=\"14\" height=\"10\" fill=\"#%s\"/>" % [L + g * 14, ly, c.to_html(false)]
	s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"10\" fill=\"#666\">0</text>" % [L + 145, ly + 9]
	s += "<text x=\"%.1f\" y=\"%.1f\" font-size=\"10\" fill=\"#666\">%.1f (урон/юнита)</text>" % [L + 165, ly + 9, maxv]
	s += "</svg>"
	return s


func _esc(s: String) -> String:
	return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
