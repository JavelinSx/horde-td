"""Сводка нагрузочных прогонов --stress-models=N: tools/out/<prefix>_<N>.jsonl -> таблица.

Выбрасывает прогрев (real <= 3 с) и сэмплы с чужим числом юнитов; FPS/кадр — среднее,
RAM/VRAM — пик за прогон. Если монитор писал бакеты (near/mid/far), добавляет
FPS по ступеням LOD: сэмпл относится к ступени доминирующего бакета, доля —
процент сэмплов ступени. Пишет tools/out/<prefix>_report.md и печатает таблицу.
"""
import json
import statistics
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parent / "out"
PREFIX = sys.argv[1] if len(sys.argv) > 1 else "stress"
STAGES = ("near", "mid", "far")


def main() -> None:
    rows = []
    for f in OUT.glob(f"{PREFIX}_*.jsonl"):
        tag = f.stem.split("_", 1)[1]
        if not tag.isdigit():
            continue
        n = int(tag)
        samples = [json.loads(line) for line in f.read_text(encoding="utf-8").splitlines() if line.strip()]
        samples = [s for s in samples if s.get("units") == n and s["real"] > 3.0]
        if not samples:
            print(f"{n}: нет сэмплов")
            continue
        stages = {k: [] for k in STAGES}
        mix = {k: [] for k in STAGES}
        by_phase = "phase" in samples[0]
        for s in samples:
            if by_phase:
                ph = s.get("phase", -1)
                if not 0 <= ph <= 2:
                    continue
                k = STAGES[ph]
            elif all(q in s for q in STAGES):
                k = max(STAGES, key=lambda q: s[q])
            else:
                continue
            stages[k].append(s["fps"])
            if all(q in s for q in STAGES):
                mix[k].append(s)
        labeled = sum(len(v) for v in stages.values())
        rows.append((
            n,
            statistics.mean(s["fps"] for s in samples),
            statistics.mean(s["process_ms"] for s in samples),
            max(s["ram_mb"] for s in samples),
            max(s["vram_mb"] for s in samples),
            {k: (statistics.mean(v) if v else None, len(v) / labeled if labeled else 0.0) for k, v in stages.items()},
            mix,
        ))
    rows.sort()
    extended = any(any(v[0] is not None for v in r[5].values()) for r in rows)
    if extended:
        lines = ["| юнитов | FPS средн | near FPS (доля) | mid FPS (доля) | far FPS (доля) | кадр мс | RAM пик МБ | VRAM пик МБ |",
                 "|---:|---:|---:|---:|---:|---:|---:|---:|"]
        for n, fps, proc, ram, vram, st, _mix in rows:
            cells = []
            for k in STAGES:
                mean, share = st[k]
                cells.append(f"{mean:.0f} ({share:.0%})" if mean is not None else "—")
            lines.append(f"| {n} | {fps:.0f} | {cells[0]} | {cells[1]} | {cells[2]} | {proc:.1f} | {ram:.0f} | {vram:.0f} |")
    else:
        lines = ["| юнитов | FPS средн | кадр мс | RAM пик МБ | VRAM пик МБ |",
                 "|---:|---:|---:|---:|---:|"]
        for n, fps, proc, ram, vram, _st, _mix in rows:
            lines.append(f"| {n} | {fps:.0f} | {proc:.1f} | {ram:.0f} | {vram:.0f} |")
    table = "\n".join(lines)
    mix_rows = []
    for n, _fps, _proc, _ram, _vram, _st, mix in rows:
        for k in STAGES:
            if mix[k]:
                mix_rows.append("| %d | %s | %.0f | %.0f | %.0f |" % (
                    n, k,
                    statistics.mean(s["near"] for s in mix[k]),
                    statistics.mean(s["mid"] for s in mix[k]),
                    statistics.mean(s["far"] for s in mix[k]),
                ))
    if mix_rows:
        table += ("\n\n## Состав бакетов по ступеням (средние инстансы)\n\n"
                  "| юнитов | ступень | near | mid | far |\n|---:|---|---:|---:|---:|\n"
                  + "\n".join(mix_rows))
    print(table)
    (OUT / f"{PREFIX}_report.md").write_text(f"# {PREFIX} ladder\n\n" + table + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
