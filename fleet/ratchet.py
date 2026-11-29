#!/usr/bin/env python3
"""Ratchet candidates, no model: the Targets and Floors a loop's Good has earned raising, by arithmetic on the weekly Goods
the dashboard reads (fleet/README.md, "Raising the bar"). One value a week: the latest valued reading of that ISO week (a
running total's value is already its 7-day gain).
  Target raise: met its Target in each of the last 3 weeks. Proposed: the median of those 3, never below the Target.
  Floor raise: on the safe side of its Floor in each of the last 4 weeks. Proposed: the worst of those 4, never looser.
The last weeks end with this week, or last week while this one has no value yet; a week with no value means no candidate.
Prints one line a candidate, or with --json {"date", "candidates": [...]}. With --record it also appends each Target
candidate to the achievements ledger (config key `achievements`), once per loop and Target, so a met goal outlives the Target
line raised over it, and the JSON lists those it added under "recorded"."""
import datetime as dt, json, math, statistics, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, LEVEL, ahead, checks, clock, goal, level, lines, memo_checkouts, num, tables, where

WEEKS = {"target": 3, "floor": 4}

def weekly(rs, now, n):
    """[(ISO week, value)] for the n weeks ending with this week (last week while this one has no value), or None."""
    latest = {}
    for r in rs:  # oldest first, so each week keeps its latest value
        if num(r.get("value")): latest[tuple(r["at"].isocalendar())[:2]] = r["value"]
    end = now if tuple(now.isocalendar())[:2] in latest else now - dt.timedelta(weeks=1)
    weeks = [tuple((end - dt.timedelta(weeks=i)).isocalendar())[:2] for i in reversed(range(n))]
    return [("%d-W%02d" % w, latest[w]) for w in weeks] if all(w in latest for w in weeks) else None

def nice(v, better, loose):
    """A value at two decimals at most: toward the loose side for a Floor, so the loop isn't below it the day it's raised."""
    if v == int(v): return int(v)
    if round(v, 2) == v: return v
    return (math.floor if better == "higher" else math.ceil)(v * 100) / 100 if loose else round(v, 2)

def change(line, number):
    """The line with its level's number replaced, keeping thousands commas when it had them."""
    m = LEVEL.search(line)
    return line[:m.start(2)] + (f"{number:,}" if "," in m.group(2) else str(number)) + line[m.end(2):]

def candidate(reg, kind, g, rs, now):
    lv, line = level(g[kind]), g[f"{kind}_line"]
    weeks = lv and weekly(rs, now, WEEKS[kind])
    if not weeks or any(ahead(lv[0], v, lv[1]) for _, v in weeks): return None
    values = [v for _, v in weeks]
    worst = min(values) if lv[1] == "higher" else max(values)
    proposed = nice(statistics.median(values) if kind == "target" else worst, lv[1], kind == "floor")
    if not ahead(proposed, lv[0], lv[1]): return None
    c = {"loop": reg["Loop"], "project": reg.get("Project", ""), "kind": kind, "owner": "supervisor" if kind == "target" else "founder",
         "file": where(g["orders_file" if kind == "target" else "charter_file"]), "better": lv[1], "current": lv[0], "proposed": proposed, "text": g[kind],
         "weeks": [{"week": w, "value": v} for w, v in weeks], "from": line, "to": change(line, proposed)}
    aim = kind == "floor" and level(g["target"])
    if aim and ahead(proposed, aim[0], aim[1]): c["note"] = f"passes the Target {g['target']}: raise the Target first"
    return c

def candidates():
    now, by, roots = clock(), checks(), memo_checkouts()
    out = []
    for reg in tables()[0]:
        g = goal(reg, roots)
        out += filter(None, (candidate(reg, k, g, by.get(reg["Loop"], []), now) for k in WEEKS))
    return {"date": now.date().isoformat(), "candidates": out}

def record(r):
    """Appends each Target candidate not yet in the achievements ledger as {date, loop, project, target, weeks, file}; returns them."""
    f, key = C["achievements"], lambda a: (a["loop"], a["target"])
    seen = {key(json.loads(l)) for l in lines(f) if l.strip()}
    new = [{"date": r["date"], "loop": c["loop"], "project": c["project"], "target": c["text"],
            "weeks": c["weeks"], "file": c["file"]} for c in r["candidates"] if c["kind"] == "target"]
    new = [a for a in new if key(a) not in seen]
    if new:
        with open(f, "a") as out: out.write("".join(json.dumps(a) + "\n" for a in new))
    return new

if __name__ == "__main__":
    r = candidates()
    if "--record" in sys.argv: r["recorded"] = record(r)
    if "--json" in sys.argv: print(json.dumps(r)); sys.exit()
    for c in r["candidates"]:
        print(f"{c['kind'].capitalize()} raise {c['loop']} ({c['owner']}): {c['current']} -> {c['proposed']} from weeks "
              + ", ".join(str(w["value"]) for w in c["weeks"]) + f" in {c['file']}: `{c['from']}` -> `{c['to']}`" + (f" ({c['note']})" if "note" in c else ""))
    if not r["candidates"]: print("no ratchet candidates")
