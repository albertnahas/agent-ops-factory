#!/usr/bin/env python3
"""Signal, no model: did each loop's spend move its North Star this week? A check asks whether a loop did its job; this asks
whether that mattered, from the Goods the KPI reads and the cost claude-run logs (fleet/README.md, "Signal").
  cost: the loop's Claude cost over the last 7 days, or None for a loop that never logs one (a cloud routine): unmeasured, not free.
  move: the Good's change in its better direction, from the latest valued reading of the last 7 days. A running total's
  value is already its 7-day gain; a level is compared with the latest reading 6 to 14 days before it. None when there's
  no such pair, never 0. dir: up, flat or down, the better direction being up.
  unit_cost: cost / move when the Good moved up and the cost is measured.
  label: signal (moved up), noise (flat or down at a measured cost of `noise_usd` or more a week), quiet (flat or down
  below it, or at an unmeasured cost) or unjudged (no move to read).
  noise_since: the first day of the loop's current run of noise days. An unjudged day neither extends nor breaks it.
  noise_days: the recorded noise days in that run, today's included; due: `noise_days` or more of them, the loops whose
  parent owes a worth-it line or a cut. Only days the ledger recorded count, so a run that skips --record never comes due.
Thresholds: config key `signal_rules`, defaults SIGNAL. Prints one line a loop, or with --json {"date", "rules", "loops",
"due"}. With --record it also appends that JSON, once a day, to the signal ledger (config key `signal`), which noise_since
reads back."""
import datetime as dt, json, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, checks, clock, finite, jsonl, tables, when

SIGNAL = {"noise_usd": 5, "noise_days": 14}
WEEK = dt.timedelta(days=7)

def costs(now):
    """{loop: cost over the 7 days to now} for every loop the ledger has ever logged a cost for."""
    out = {}
    for r in jsonl(C["ledger"]):
        at, cost = when(r.get("date")), finite(r.get("cost"))
        if cost is None or not isinstance(r.get("loop"), str): continue
        out[r["loop"]] = out.get(r["loop"], 0) + (cost if at and now - WEEK < at <= now else 0)
    return {k: round(v, 2) for k, v in out.items()}

def move(rs, now):
    """(move in the better direction, the latest valued reading) or (None, that reading or None)."""
    valued = [r for r in rs if finite(r.get("value")) is not None and r.get("better") in ("higher", "lower")]
    last = valued[-1] if valued and valued[-1]["at"] > now - WEEK else None
    if not last: return None, None
    sign = 1 if last["better"] == "higher" else -1
    if "total" in last: return sign * last["value"], last
    before = [r for r in valued if last["at"] - 2 * WEEK <= r["at"] <= last["at"] - dt.timedelta(days=6) and r["better"] == last["better"]]
    return (sign * (last["value"] - before[-1]["value"]) if before else None), last

def carried(history, loop):
    """noise_since from the latest earlier day that judged the loop, when that day called it noise."""
    for day in reversed(history):
        e = next((e for e in day.get("loops", []) if e.get("loop") == loop), None)
        if e and e.get("label") != "unjudged": return e.get("noise_since") if e.get("label") == "noise" else None
    return None

def read():
    now, by, rules = clock(), checks(), {**SIGNAL, **C.get("signal_rules", {})}
    today, spent, out = now.date().isoformat(), costs(now), []
    history = [d for d in jsonl(C["signal"]) if isinstance(d.get("date"), str) and d["date"] < today]
    for reg in tables()[0]:
        loop = reg["Loop"]
        m, last = move(by.get(loop, []), now)
        cost = spent.get(loop)
        label = ("unjudged" if m is None else "signal" if m > 0 else
                 "noise" if cost is not None and cost >= rules["noise_usd"] else "quiet")
        e = {"loop": loop, "project": reg.get("Project", ""), "parent": reg.get("Parent", "").strip() or None, "cost": cost,
             "good": last and last["value"], "total": last and last.get("total"), "as_of": last and last["at"].date().isoformat(),
             "move": m, "dir": None if m is None else "up" if m > 0 else "down" if m < 0 else "flat",
             "unit_cost": round(cost / m, 2) if m and m > 0 and cost is not None else None, "label": label,
             "noise_since": None, "noise_days": 0}
        if label == "noise": e["noise_since"] = carried(history, loop) or today
        elif label == "unjudged": e["noise_since"] = carried(history, loop)
        if e["noise_since"]:
            e["noise_days"] = (label == "noise") + sum(any(x.get("loop") == loop and x.get("label") == "noise" for x in d.get("loops", []))
                                                       for d in history if d["date"] >= e["noise_since"])
        out.append(e)
    due = [e["loop"] for e in out if e["label"] == "noise" and e["noise_days"] >= rules["noise_days"]]
    return {"date": today, "rules": rules, "loops": out, "due": due}

def record(r):
    """Appends the day's reading to the signal ledger unless that day is already there; returns whether it wrote."""
    if any(d.get("date") == r["date"] for d in jsonl(C["signal"])): return False
    with open(C["signal"], "a") as f: f.write(json.dumps(r) + "\n")
    return True

if __name__ == "__main__":
    r = read()
    if "--record" in sys.argv: r["recorded"] = record(r)
    if "--json" in sys.argv: print(json.dumps(r)); sys.exit()
    money = lambda v: "unmeasured" if v is None else f"${v:.2f}"
    for e in r["loops"]:
        print(f"{e['label']:8} {e['loop']}: {money(e['cost'])} this week, Good {e['good']} ({e['dir'] or 'no move'}"
              + (f", {money(e['unit_cost'])} a unit" if e["unit_cost"] is not None else "") + ")"
              + (f", noise since {e['noise_since']}" if e["noise_since"] else ""))
    for loop in r["due"]: print(f"due: {loop} has been noise for {r['rules']['noise_days']} days or more; its parent owes a worth-it line or a cut")
