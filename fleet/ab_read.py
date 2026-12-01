#!/usr/bin/env python3
"""An A/B Order's reading, no model: what docs/FACTORY_PLAYBOOK.md says under "A/B Orders", done by arithmetic.
A run follows arm A when its local start date's ordinal is even and B when odd, and claude-run logs the arm it says it
followed. Each run is paired with its loop's next check line before the next run. Days average their runs' Goods, so two
runs on one day count once, and each arm needs MIN days with a Good. B wins when its mean beats A's by more than two
standard errors and its checks passed at least as often; A wins the other way round; anything else is no difference, and
A stays. A run that ended without its final reply (a crash, a usage limit) logs no arm: it still owes its day's arm, and
its check counts in that arm's pass rate. A run that finished but logged no arm, or the wrong one, makes the window
unreadable, and so does a check in the window that carries a running total, whose Goods are 7-day gains that leak
across arms.
Usage: ab_read.py <loop> <from YYYY-MM-DD> [<to YYYY-MM-DD>] [--json]   The window is from..to inclusive, to defaulting
to today. Exits 0 with a verdict, 1 when the window can't be read."""
import datetime as dt, json, statistics, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, ahead, clock, finite, jsonl, name, when

MIN = 5  # days with a Good per arm before a verdict

def arm(day): return "AB"[day.toordinal() % 2]

def read(loop, start, end):
    rs = sorted(((when(r.get("date")), r) for r in jsonl(C["ledger"]) if name(r.get("loop")) == loop), key=lambda x: x[0] or dt.datetime.min)
    rs = [(at, r) for at, r in rs if at and at <= clock()]
    runs, wrong, total = [], [], False
    for i, (at, r) in enumerate(rs):
        if "subtype" not in r: continue
        began = at - dt.timedelta(seconds=finite(r.get("secs")) or 0)
        if not start <= began.date() <= end: continue
        check = next((c for _, c in rs[i + 1:] if "subtype" in c or "check" in c), None)
        check = check if check and "check" in check else None
        total = total or bool(check and finite(check.get("total")) is not None)
        finished = r.get("exit") in (0, None) and r.get("is_error") is not True and r.get("subtype") == "success"
        if finished and r.get("arm") != arm(began.date()): wrong.append(f"{began:%Y-%m-%d %H:%M} logged {r.get('arm') or 'no arm'}, owed {arm(began.date())}")
        runs.append((began.date(), arm(began.date()), check))
    out = {"loop": loop, "from": start.isoformat(), "to": end.isoformat(), "runs": len(runs)}
    if total: return {**out, "verdict": "unreadable", "why": "its Good is a running total, whose 7-day gains leak across arms"}
    if wrong: return {**out, "verdict": "unreadable", "why": f"{len(wrong)} run(s) didn't log the arm they owed: " + "; ".join(wrong[:5])}
    better = next((c["better"] for _, c in reversed(rs) if c.get("better") in ("higher", "lower")), None)
    arms = {}
    for a in "AB":
        checks = [c for _, x, c in runs if x == a and c]
        days = {}
        for d, x, c in runs:
            if x == a and c and finite(c.get("value")) is not None: days.setdefault(d, []).append(c["value"])
        means = [statistics.mean(v) for v in days.values()]
        arms[a] = {"days": len(means), "mean": statistics.mean(means) if means else None,
                   "var": statistics.variance(means) if len(means) > 1 else None,
                   "pass_rate": sum(c["check"] == "pass" for c in checks) / len(checks) if checks else None}
    a, b = arms["A"], arms["B"]
    out["arms"] = {k: {f: v[f] for f in ("days", "mean", "pass_rate")} for k, v in arms.items()}
    if not better: return {**out, "verdict": "unreadable", "why": "no check in the ledger says which way its Good is better"}
    if min(a["days"], b["days"]) < MIN: return {**out, "verdict": "too few", "why": f"each arm needs {MIN} days with a Good: A has {a['days']}, B {b['days']}"}
    margin = 2 * (a["var"] / a["days"] + b["var"] / b["days"]) ** 0.5
    out.update(better=better, margin=margin)
    wins = lambda x, y: ahead(x["mean"], y["mean"], better) and abs(x["mean"] - y["mean"]) > margin and x["pass_rate"] >= y["pass_rate"]
    out["verdict"] = "B wins" if wins(b, a) else "A wins" if wins(a, b) else "no difference"
    return out

if __name__ == "__main__":
    args = [x for x in sys.argv[1:] if x != "--json"]
    if len(args) not in (2, 3): sys.exit(__doc__)
    loop, start = args[0], dt.date.fromisoformat(args[1])
    end = dt.date.fromisoformat(args[2]) if len(args) == 3 else clock().date()
    r = read(loop, start, end)
    if "--json" in sys.argv: print(json.dumps(r))
    else:
        print(f"{loop} {r['from']}..{r['to']}: {r['verdict']}" + (f", {r['why']}" if "why" in r else ""))
        for k, v in r.get("arms", {}).items():
            print(f"  {k}: {v['days']} days" + (f", mean {v['mean']:.4g}" if v["mean"] is not None else "")
                  + (f", checks passed {v['pass_rate']:.0%}" if v["pass_rate"] is not None else ""))
        if "margin" in r: print(f"  a win needs a gap past {r['margin']:.4g} ({r['better']} is better)")
    sys.exit(r["verdict"] == "unreadable")
