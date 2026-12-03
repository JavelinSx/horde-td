# -*- coding: utf-8 -*-
"""Сводка балансных прогонов бота: per-race агрегаты + финальные владения фракций.

Читает tools/out/bot_runs.jsonl и bot_log.jsonl, печатает таблицы и пишет
tools/out/balance_review.md. Запуск: python tools/bot/review_runs.py
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "out"
RACES = ["Грозовые Кланы (iron)", "Стальной Рой (hydrogen)", "Шипастое Племя (oxygen)", "Пепельный Завет (sulfur)"]


def load(name):
    p = OUT / name
    if not p.exists():
        return []
    return [json.loads(l) for l in p.read_text(encoding="utf-8").splitlines() if l.strip()]


def main():
    runs = load("bot_runs.jsonl")
    log = load("bot_log.jsonl")
    if not runs:
        print("нет bot_runs.jsonl — сначала прогон run_bot.gd")
        return 1
    final_owner = {}
    last_econ = {}
    for e in log:
        s = e.get("seed")
        if e.get("kind") == "capture":
            final_owner.setdefault(s, {})[e["cell"]] = e["to"]
        elif e.get("kind") == "econ":
            last_econ[s] = e
    lines = ["# Балансный прогон бота (mirror, ростер рас)", ""]
    lines.append("| раса | партий | побед | win% | сред. время | сред. гексов | dealt | taken | losses |")
    lines.append("|---|---|---|---|---|---|---|---|---|")
    print(lines[-2])
    print(lines[-1])
    for r in range(4):
        rs = [x for x in runs if x.get("race", 0) == r]
        if not rs:
            continue
        n = len(rs)
        wins = sum(1 for x in rs if x["win"])
        avg = lambda k: sum(float(x.get(k, 0)) for x in rs) / n
        row = "| %s | %d | %d | %.0f | %.0f | %.1f | %.0f | %.0f | %.0f |" % (
            RACES[r], n, wins, 100.0 * wins / n, avg("time"), avg("owned_final"),
            avg("dealt"), avg("taken"), avg("losses"))
        lines.append(row)
        print(row)
    lines += ["", "## Финальные владения по партиям (из capture-логов)", ""]
    lines.append("| seed | раса игрока | победа | время | Кланы | Рой | Племя | Завет | нейтрал |")
    lines.append("|---|---|---|---|---|---|---|---|---|")
    print(lines[-2])
    print(lines[-1])
    for x in runs:
        s = x["seed"]
        own = final_owner.get(s, {})
        cnt = [0, 0, 0, 0]
        for o in own.values():
            if 0 <= o <= 3:
                cnt[o] += 1
        neutral = 362 - sum(cnt)
        row = "| %d | %s | %s | %.0f | %d | %d | %d | %d | %d |" % (
            s, RACES[x.get("race", 0)].split(" ")[-1].strip("()"), "да" if x["win"] else "нет",
            x["time"], cnt[0], cnt[1], cnt[2], cnt[3], neutral)
        lines.append(row)
        print(row)
    (OUT / "balance_review.md").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("saved", OUT / "balance_review.md")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
