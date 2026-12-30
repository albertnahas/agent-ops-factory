#!/usr/bin/env python3
"""Outcome check for an improver run (improver/IMPROVER.md): at least one loop with Improver on, today's KPI line for every loop with Improver on, a revert PR
for every reverted change, at most one open change per loop (open: readable with no outcome yet, today's included), and each
change opened today pre-registered in full, its window 1 to 3 runs, on a loop with Improver on. Prints its hit rate once a change is
read, and as its Good the changes kept in the last 30 days whose loop's Good was better after than before, less any that
opened with `good_unrelated`."""
import sys
from collections import Counter
from datetime import date
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "fleet"))
from fleet import C, OPENS, ahead, clock, jsonl, num, opted_in, tables
from improve_read import history, hit_rate, readable, unrelated

now, (first, merged) = clock(), history()
today = now.date().isoformat()
loops = {r["Loop"] for r in tables()[0] if opted_in(r)}
read = {r.get("loop") for r in jsonl(C["kpi"]) if r.get("date") == today}
new = [c for c in first.values() if c.get("date") == today]
open_on = Counter(c.get("loop") for c in merged.values() if c.get("outcome") in (None, "pending") and readable(c))
bad = ["no loop has Improver on, so nothing was read"] * (not loops) + [f"no KPI line today for {l}" for l in sorted(loops - read)] + \
      [f"{c['id']} was reverted with no revert_pr" for c in merged.values() if c.get("outcome") == "reverted" and not c.get("revert_pr")] + \
      [f"{l} has {n} open changes, at most 1" for l, n in sorted(open_on.items()) if n > 1] + \
      [f"{c['id']} lacks {', '.join(k for k in OPENS if c.get(k) in (None, '', []))}" for c in new if any(c.get(k) in (None, "", []) for k in OPENS)] + \
      [f"{c['id']} has runs {c['runs']!r}, not 1, 2 or 3" for c in new if c.get("runs") is not None and not (type(c["runs"]) is int and 1 <= c["runs"] <= 3)] + \
      [f"{c['id']} names {c.get('loop')}, which hasn't Improver on" for c in new if c.get("loop") not in loops]
hits, n = hit_rate(merged)
lifted = sum(c.get("outcome") == "kept" and num(c.get("baseline")) and num(c.get("after")) and ahead(c["after"], c["baseline"], c.get("better"))
             and not unrelated(first[str(c["id"])]) and (now.date() - date.fromisoformat(str(first[c["id"]].get("date")))).days <= 30 for c in merged.values())
print("; ".join(bad) or f"read {len(loops)} loops, {len(new)} changes opened today, {sum(open_on.values())} open, hit rate {hits} of {n}")
print(f"good: {lifted} higher")
sys.exit(1 if bad else 0)
