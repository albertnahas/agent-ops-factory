#!/usr/bin/env python3
"""A supervisor's coverage, checked by a script, no model. Its newest report must give every loop the registry gives it one
line, `- <loop>: <kept|changed|retired|paused> · read through YYYY-MM-DD` (fleet/due.py has the optional `reviewed` and
`next check` dates), and nothing fleet/due.py owes may be left from before today: a checkpoint passed and still in place, an
event since the loop's last review, a loop with no Next check. A loop that ran before its review must have been read through at
least that date: a run is a model run's own ledger line (one with a cost), or any line for a loop that runs no model, as its
idle check lines found nothing new. This proves coverage, that each checkpoint was acted on and that each claim fits the ledger.
It can't prove the reading was good.
Usage: supervision.py <supervisor> <report or reports folder>   Exits 1 with each gap, else 0 with the loops reviewed."""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, iso, jsonl, when
from due import owed

def review(supervisor, path):
    """(loops it supervises, gaps)."""
    today, day, said, out = owed(supervisor, path)
    if not day: return [], [f"{path}: no report named YYYY-MM-DD.md, so no review is known"]
    runs, model = {}, set()
    for r in jsonl(C["ledger"]):
        at = when(str(r.get("date", "")))
        if r.get("loop") in out and at:
            runs.setdefault(r["loop"], []).append((at.date(), "cost" in r))
            if "cost" in r: model.add(r["loop"])
    # A loop that runs a model ran when claude-run logged a cost; its check lines on other days only looked for new work.
    runs = {loop: [d for d, paid in rs if paid or loop not in model] for loop, rs in runs.items()}
    gaps = []
    for loop, why in out.items():
        mine = said.get(loop)
        if not mine: gaps.append(f"{loop}: no `- {loop}: <decision> · read through <date>` line"); continue
        if len(mine) > 1: gaps.append(f"{loop}: named on more than one line, so which verdict stands is unclear"); continue
        through, reviewed = iso(mine[0][0]), iso(mine[0][1])
        ran = reviewed and max((d for d in runs.get(loop, []) if d < reviewed), default=None)
        if not reviewed or reviewed > day: gaps.append(f"{loop}: reviewed {mine[0][1]}, which is no date on or before {day}")
        elif not through or through > reviewed: gaps.append(f"{loop}: read through {mine[0][0]}, which is no date on or before {reviewed}")
        elif ran and ran > through: gaps.append(f"{loop}: read through {through}, but it ran on {ran}")
        gaps += [f"{loop}: {w}" for d, w in why if d is None or d < today]
    return list(out), gaps or ([] if out else [f"no registry row names {supervisor} as its Supervisor"])

if __name__ == "__main__":
    if len(sys.argv) != 3: sys.exit(__doc__)
    mine, gaps = review(*sys.argv[1:])
    print("\n".join(gaps) or f"reviewed all {len(mine)}: {', '.join(mine)}")
    sys.exit(1 if gaps else 0)
