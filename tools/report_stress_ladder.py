"""Сводка лестницы стресс-пролётов: tools/out/stress2_N.jsonl (без LOD) и
stresslod_N.jsonl (с LOD). Сэмплы группируются по фазам пролёта 0/1/2
(чистые удержания; переходы -1 исключаются), FPS/кадр — среднее по фазе,
бакеты — медианный сэмпл. Отчёт: stdout + tools/out/ladder2_report.md.

Запуск: python tools/report_stress_ladder.py
"""
import collections
import json
import statistics
from pathlib import Path

OUT = Path(__file__).resolve().parent / "out"
NS = (1000, 2000, 3000, 4000, 5000, 6000)
PHASE_DIST = {0: 14.0, 1: 45.0, 2: 130.0}


def phases(path):
    g = collections.defaultdict(list)
    with open(path, encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            r = json.loads(line)
            if r.get("phase", -1) in (0, 1, 2):
                g[r["phase"]].append(r)
    return g


def main():
    rows = []
    for mode, pref in (("без LOD", "stress2"), ("с LOD", "stresslod")):
        for n in NS:
            p = OUT / f"{pref}_{n}.jsonl"
            if not p.exists():
                continue
            g = phases(p)
            for ph in (0, 1, 2):
                v = g.get(ph, [])
                if not v:
                    continue
                med = v[len(v) // 2]
                # Медиана: разовый спад кадра от сохранения скриншота фазы
                # (readback GPU) не должен тянуть среднее.
                rows.append({
                    "mode": mode, "n": n, "phase": ph,
                    "dist": med.get("dist", PHASE_DIST[ph]),
                    "fps": statistics.median(r["fps"] for r in v),
                    "ms": statistics.median(r["process_ms"] for r in v),
                    "near": med["near"], "mid": med["mid"], "far": med["far"],
                    "samples": len(v),
                })
    md = ["# Лестница стресс-пролёта 1000–6000 (RTX 4060, открытое окно)",
          "",
          "Пролёт: удержания dist 14 / 45 / 130 (фазы 0/1/2), переходы исключены.",
          "Без LOD: force_detail держит все N моделей на всех фазах.",
          "С LOD: стадия 1 — каждый 2-й юнит, стадия 2 — группы 10:1/30:1,",
          "стадия 3 — один гигант на войско; near/mid/far = инстансы стадий.",
          "FPS и кадр — медиана по фазе (разовый readback скриншота не влияет).",
          "",
          "| Режим | N | Фаза | dist | FPS | кадр ms | near/mid/far | сэмплов |",
          "|---|---|---|---|---|---|---|---|"]
    for r in rows:
        md.append("| {mode} | {n} | {phase} | {dist:.0f} | {fps:.1f} | {ms:.2f} | {near}/{mid}/{far} | {samples} |".format(**r))
    md += ["", "## Выигрыш LOD по фазам (FPS с LOD / без LOD)", "",
           "| N | фаза 0 (near) | фаза 1 (mid) | фаза 2 (far) |", "|---|---|---|---|"]
    by = {(r["mode"], r["n"], r["phase"]): r for r in rows}
    for n in NS:
        cells = []
        for ph in (0, 1, 2):
            a = by.get(("без LOD", n, ph))
            b = by.get(("с LOD", n, ph))
            cells.append(f"{b['fps'] / a['fps']:.2f}x ({a['fps']:.0f}→{b['fps']:.0f})" if a and b and a["fps"] > 0 else "—")
        md.append(f"| {n} | " + " | ".join(cells) + " |")
    text = "\n".join(md) + "\n"
    print(text)
    (OUT / "ladder2_report.md").write_text(text, encoding="utf-8")


if __name__ == "__main__":
    main()
