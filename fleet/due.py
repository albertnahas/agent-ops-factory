#!/usr/bin/env python3
"""What a supervisor owes its loops today, no model: each loop the registry's Parent (or Supervisor) column gives it that is
due for a review, and why. A loop is due when
  - it has never been reviewed: no line for it in the supervisor's newest report;
  - a checkpoint its supervisor chose is today or past: a date in an Order row's Read date cell, or its Next check (the
    Orders file's `Next check:` line, else `next check YYYY-MM-DD` on its review line). A checkpoint stays due until the
    supervisor's edit moves or removes it;
  - it has no Next check at all, once reviewed;
  - since its last review, its Good fell below its Floor, its newest report asked for an Orders change (a fired stop rule is
    one), or the improver's newest report sent its supervisor a note about it. A breach or report dated the day of the review
    counts as unread, since a child that runs after its supervisor lands it after that review; a supervisor that did read it sees it
    once more the next day.
A Target met at a due Next check says so, for the supervisor to decide its raise there. A Floor raise fleet/ratchet.py proposes
is listed for the loop's parent (the chief's for a loop with no parent) when its Next check is due too, so the parent makes it
or declines it by moving that check; it is never a review owed.
The newest report is the supervisor's latest dated YYYY-MM-DD.md: give the file, or its folder. It carries one line for every
loop, `- <loop>: <kept|changed|retired|paused> · read through YYYY-MM-DD`, then optionally `· reviewed YYYY-MM-DD` (the day of
the review, when an earlier one is carried forward; else the report's date) and `· next check YYYY-MM-DD`.
Usage: due.py <supervisor> <report or reports folder>   Prints one line a reason, or that nothing is due. Always exits 0."""
import datetime as dt, re, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import (DAY, checks, clock, goal, iso, items_under, kpi, links, memo_checkouts, newest_report, read, tables)
from ratchet import WEEKS, floor, met, parents

LINE = re.compile(r"^\s*[-*]\s*\**`?([A-Za-z0-9_.-]+)`?\**:\s*\**(kept|changed|retired|paused)\b.*?read through (\S+?)[,;.)]?(?=\s|$).*$", re.M | re.I)

def newest(path):
    """The report a path names: the file itself, or the latest YYYY-MM-DD.md in the folder (None when it has none)."""
    p = Path(path).expanduser()
    if not p.is_dir(): return p
    return max((f for f in p.iterdir() if re.fullmatch(r"\d{4}-\d{2}-\d{2}\.md", f.name)), default=None)

def lines(report):
    """{loop: [(read through, reviewed, next check), ...]} from a report's review lines, dates as written."""
    day = report and iso((DAY.search(report.name) or [""])[0])
    out = {}
    for m in LINE.finditer(report.read_text(errors="replace") if report and report.is_file() else ""):
        loop, through = m.group(1, 3)
        reviewed, nxt = (re.search(rf"\b{k} (\d[\d-]*\d)", m.group(0), re.I) for k in ("reviewed", "next check"))
        out.setdefault(loop, []).append((through, reviewed.group(1) if reviewed else day and day.isoformat(), nxt and nxt.group(1)))
    return day, out

def owed(supervisor, path):
    """(today, the report's date, its review lines, {loop: [(date or None, reason)]}) for every loop the supervisor has."""
    now, roots, by = clock(), memo_checkouts(), checks()
    today, report = now.date(), newest(path)
    day, said = lines(report)
    regs, sup = tables()[0], links(*tables())[0]
    improver = next((g for g in (goal(r, roots) for r in regs) if g["charter_file"] and g["charter_file"].name == "IMPROVER.md"), None)
    notes = improver and newest_report(improver["charter_file"], improver["text"])
    out = {}
    for reg in regs:
        loop = reg["Loop"]
        if sup.get(loop, {}).get("supervisor") != supervisor: continue
        g, why = goal(reg, roots), []
        mine = said.get(loop, [])
        reviewed = iso(mine[-1][1]) if mine else None
        cp = g["checkpoints"]
        nxt = cp["next"] if g["orders_file"] else iso(mine[-1][2]) if mine else None
        if not mine: why.append((None, "never reviewed: no line for it in the newest report"))
        why += [(d, f"Order {name!r} reaches its read date {d}") for d, name in cp["orders"] if d <= today]
        if not nxt:
            if mine: why.append((None, "no Next check: " + ("its Orders have no `Next check:` line" if g["orders_file"] else "its review line has no `next check` date")))
        elif nxt <= today:
            why.append((nxt, f"next check {nxt}"))
            if met(g, by.get(loop, [])): why.append((nxt, f"Target met ({g['target']}): decide its raise"))
        k = kpi(loop, by.get(loop, []), [], today.isoformat(), False, g["floor"], g["target"])
        if k["kpi"] == "below" and (not reviewed or iso(k["since"]) >= reviewed):
            why.append((iso(k["since"]), f"below its Floor since {k['since']} ({k['value']} against {k['bar']})"))
        rep = g["charter_file"] and newest_report(g["charter_file"], g["text"])
        at = rep and iso(DAY.search(rep.name).group(0))
        if at and (not reviewed or at >= reviewed) and (asks := [a for a in items_under(read(rep), "orders? requests?") if not re.match(r"(none|nothing)\b", a, re.I)]):
            why.append((at, f"{len(asks)} Orders request(s) in its {at} report"))
        at = notes and iso(DAY.search(notes.name).group(0))
        if at and (not reviewed or at >= reviewed) and any(re.match(rf"{re.escape(loop)}\s*:", n) for n in items_under(read(notes), "notes?")):
            why.append((at, f"an improver note in its {at} report"))
        out[loop] = why
    return today, day, said, out

def floors(supervisor, path):
    """[(loop, reason)] for each Floor raise fleet/ratchet.py proposes for a loop the supervisor is the parent of, at its due Next check."""
    now, roots, by, up, said = clock(), memo_checkouts(), checks(), parents(), lines(newest(path))[1]
    def due(loop, g):
        nxt = g["checkpoints"]["next"] if g["orders_file"] else iso(said[loop][-1][2]) if said.get(loop) else None
        return nxt and nxt <= now.date()
    return [(reg["Loop"], f"Floor held {WEEKS} weeks ({', '.join(str(w['value']) for w in c['weeks'])}): raise it to {c['proposed']} or say why not"
                          + (f" ({c['note']})" if "note" in c else ""))
            for reg in tables()[0] if up.get(reg["Loop"]) == supervisor and (g := goal(reg, roots)) and due(reg["Loop"], g)
            and (c := floor(reg, g, by.get(reg["Loop"], []), now, supervisor))]

if __name__ == "__main__":
    if len(sys.argv) != 3: sys.exit(__doc__)
    today, _, _, out = owed(*sys.argv[1:])
    due = [(loop, w) for loop, why in out.items() for _, w in why] + floors(*sys.argv[1:])
    print("\n".join(f"{loop}: {w}" for loop, w in due) or f"nothing due on {today} for {len(out)} loops")
