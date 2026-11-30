#!/usr/bin/env python3
"""Ratchet candidates, no model: the Targets a loop met at its checkpoint and the Floors its Good has earned raising, from the
Goods the dashboard reads (fleet/README.md, "Raising the bar").
  Target met: its Orders' Next check is today or past and its latest Good meets the Target. The supervisor decides the raise
  there, so no number is proposed.
  Floor raise: on the safe side of its Floor in each of the last 4 weeks, one value a week: the latest valued reading of that
  ISO week (a running total's value is already its 7-day gain). Proposed: the worst of those 4, never looser. The weeks end
  with this week, or last week while this one has no value yet; a week with no value means no candidate.
Prints one line a candidate, or with --json {"date", "candidates": [...]}. With --record it also appends each Target
candidate to the achievements ledger (config key `achievements`), once per loop and Target, so a met goal outlives the Target
line raised over it, and the JSON lists those it added under "recorded"."""
import datetime as dt, json, math, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, LEVEL, ahead, checks, clock, goal, level, lines, memo_checkouts, num, tables, where

WEEKS = 4  # the Floor's, the founder's number

def weekly(rs, now, n):
    """[(ISO week, value)] for the n weeks ending with this week (last week while this one has no value), or None."""
    latest = {}
    for r in rs:  # oldest first, so each week keeps its latest value
        if num(r.get("value")): latest[tuple(r["at"].isocalendar())[:2]] = r["value"]
    end = now if tuple(now.isocalendar())[:2] in latest else now - dt.timedelta(weeks=1)
    weeks = [tuple((end - dt.timedelta(weeks=i)).isocalendar())[:2] for i in reversed(range(n))]
    return [("%d-W%02d" % w, latest[w]) for w in weeks] if all(w in latest for w in weeks) else None

def nice(v, better):
    """A Floor at two decimals at most, toward the loose side, so the loop isn't below it the day it's raised."""
    if v == int(v): return int(v)
    if round(v, 2) == v: return v
    return (math.floor if better == "higher" else math.ceil)(v * 100) / 100

def met(g, rs):
    """The latest valued Good when it meets the loop's Target, else None."""
    aim, valued = level(g["target"]), [r for r in rs if num(r.get("value"))]
    return valued[-1] if aim and valued and not ahead(aim[0], valued[-1]["value"], aim[1]) else None

def change(line, number):
    """The line with its level's number replaced, keeping thousands commas when it had them."""
    m = LEVEL.search(line)
    return line[:m.start(2)] + (f"{number:,}" if "," in m.group(2) else str(number)) + line[m.end(2):]

def target(reg, g, rs, now):
    """The Target met at its checkpoint: the Orders' Next check is today or past and the latest Good meets it."""
    nxt, last = g["checkpoints"]["next"], met(g, rs)
    if not (g["orders_file"] and nxt and nxt <= now.date() and last): return None
    return {"loop": reg["Loop"], "project": reg.get("Project", ""), "kind": "target", "owner": "supervisor", "file": where(g["orders_file"]),
            "better": level(g["target"])[1], "current": level(g["target"])[0], "value": last["value"], "as_of": last["at"].date().isoformat(),
            "checkpoint": nxt.isoformat(), "text": g["target"], "from": g["target_line"]}

def floor(reg, g, rs, now):
    lv, line = level(g["floor"]), g["floor_line"]
    weeks = lv and weekly(rs, now, WEEKS)
    if not weeks or any(ahead(lv[0], v, lv[1]) for _, v in weeks): return None
    values = [v for _, v in weeks]
    proposed = nice(min(values) if lv[1] == "higher" else max(values), lv[1])
    if not ahead(proposed, lv[0], lv[1]): return None
    c = {"loop": reg["Loop"], "project": reg.get("Project", ""), "kind": "floor", "owner": "founder", "file": where(g["charter_file"]),
         "better": lv[1], "current": lv[0], "proposed": proposed, "text": g["floor"],
         "weeks": [{"week": w, "value": v} for w, v in weeks], "from": line, "to": change(line, proposed)}
    aim = level(g["target"])
    if aim and ahead(proposed, aim[0], aim[1]): c["note"] = f"passes the Target {g['target']}: raise the Target first"
    return c

def candidates():
    now, by, roots = clock(), checks(), memo_checkouts()
    out = []
    for reg in tables()[0]:
        g = goal(reg, roots)
        out += filter(None, (f(reg, g, by.get(reg["Loop"], []), now) for f in (target, floor)))
    return {"date": now.date().isoformat(), "candidates": out}

def record(r):
    """Appends each Target candidate not yet in the achievements ledger as {date, loop, project, target, value, checkpoint, file}; returns them."""
    f, key = C["achievements"], lambda a: (a["loop"], a["target"])
    seen = {key(json.loads(l)) for l in lines(f) if l.strip()}
    new = [{"date": r["date"], "loop": c["loop"], "project": c["project"], "target": c["text"],
            "value": c["value"], "checkpoint": c["checkpoint"], "file": c["file"]} for c in r["candidates"] if c["kind"] == "target"]
    new = [a for a in new if key(a) not in seen]
    if new:
        with open(f, "a") as out: out.write("".join(json.dumps(a) + "\n" for a in new))
    return new

if __name__ == "__main__":
    r = candidates()
    if "--record" in sys.argv: r["recorded"] = record(r)
    if "--json" in sys.argv: print(json.dumps(r)); sys.exit()
    for c in r["candidates"]:
        if c["kind"] == "target": print(f"Target met {c['loop']} (supervisor): {c['value']} against {c['current']} at its {c['checkpoint']} checkpoint in {c['file']}: `{c['from']}`")
        else: print(f"Floor raise {c['loop']} (founder): {c['current']} -> {c['proposed']} from weeks " + ", ".join(str(w["value"]) for w in c["weeks"])
                    + f" in {c['file']}: `{c['from']}` -> `{c['to']}`" + (f" ({c['note']})" if "note" in c else ""))
    if not r["candidates"]: print("no ratchet candidates")
