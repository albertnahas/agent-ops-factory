#!/usr/bin/env python3
"""Ratchet candidates, no model: the Targets a loop met at its checkpoint and the Floors its Good has earned raising, from the
Goods the dashboard reads (fleet/README.md, "Raising the bar").
  Target met: its Orders' Next check is today or past and its latest Good meets the Target. The supervisor decides the raise
  there, so no number is proposed.
  Floor raise: on the safe side of its Floor in each of the last 4 weeks, one value a week: the worst valued reading of that
  ISO week (a running total's value is already its 7-day gain). Proposed: the worst of those 4, never looser. The weeks end
  with this week, or last week while this one has no value yet; a week with no value means no candidate, and neither does a
  Floor that is a share (`%` right after its number) over a Good that isn't, or the other way round. The loop's parent
  decides it: its Parent, or the chief for a loop whose Parent is blank or you, the chief's own included.
Prints one line a candidate, or with --json {"date", "candidates": [...]}. With --record it also appends each Target
candidate to the achievements ledger (config key `achievements`), once per loop and Target, so a met goal outlives the Target
line raised over it, and the JSON lists those it added under "recorded". It also keeps the level-change ledger (config key
`levels`): each loop's Floor and Target as last seen, and a row for each change since, with the commit that made it, which
the JSON lists under "changed". A loop seen the first time is only noted, so nothing is announced then."""
import datetime as dt, json, math, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, LEVEL, ahead, checks, clock, git, goal, level, lines, links, memo_checkouts, num, on_github, tables, where

WEEKS = 4  # the Floor's, the founder's number

def weekly(rs, now, n, better):
    """[(ISO week, its worst value)] for the n weeks ending with this week (last week while this one has no value), or None."""
    latest, worst = {}, min if better == "higher" else max
    for r in rs:
        if num(r.get("value")): w = tuple(r["at"].isocalendar())[:2]; latest[w] = worst(latest.get(w, r["value"]), r["value"])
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

def parents():
    """Loop -> the loop that decides its Floor raise: its Parent, else the chief (also for the chief itself), else you."""
    ls = links(*tables())[0]
    chief = next((l for l, x in ls.items() if x["role"] == "chief"), "you")
    return {l: x["supervisor"] if x["supervisor"] not in (None, "you") else chief for l, x in ls.items()}

def share(text):
    """Whether a Floor's level is a share: `%` right after its number."""
    m = LEVEL.search(text)
    return text[m.end(2):m.end(2) + 1] == "%"

def floor(reg, g, rs, now, parent):
    lv, line = level(g["floor"]), g["floor_line"]
    valued = [r for r in rs if num(r.get("value"))]
    weeks = lv and valued and share(g["floor"]) == (valued[-1].get("unit") == "%") and weekly(rs, now, WEEKS, lv[1])
    if not weeks or any(ahead(lv[0], v, lv[1]) for _, v in weeks): return None
    values = [v for _, v in weeks]
    proposed = nice(min(values) if lv[1] == "higher" else max(values), lv[1])
    if not ahead(proposed, lv[0], lv[1]): return None
    c = {"loop": reg["Loop"], "project": reg.get("Project", ""), "kind": "floor", "owner": "parent", "parent": parent, "file": where(g["charter_file"]),
         "better": lv[1], "current": lv[0], "proposed": proposed, "text": g["floor"],
         "weeks": [{"week": w, "value": v} for w, v in weeks], "from": line, "to": change(line, proposed)}
    aim = level(g["target"])
    if aim and ahead(proposed, aim[0], aim[1]): c["note"] = f"passes the Target {g['target']}: raise the Target first"
    return c

def candidates():
    """The day's candidates, and each loop's goal and parent for record()."""
    now, by, roots, up = clock(), checks(), memo_checkouts(), parents()
    out, goals = [], []
    for reg in tables()[0]:
        loop, g = reg["Loop"], goal(reg, roots)
        rs = by.get(loop, [])
        out += filter(None, (target(reg, g, rs, now), floor(reg, g, rs, now, up[loop])))
        goals.append((loop, g, up[loop]))
    return {"date": now.date().isoformat(), "candidates": out}, goals

def said(text):
    """A Floor or Target's level as written, `at least 40%`, or the whole text when it has none."""
    m = LEVEL.search(text)
    return text[m.start():m.end(2) + share(text)] if m else text

def commit(path):
    """(subject, link) of the newest commit to a file: on its repo's default branch when it's on GitHub, else its checkout's HEAD."""
    g = on_github(path)
    sha, _, subject = git(path.parent, "log", "-1", "--format=%H%x09%s", *([g[1], "--", f":(top){g[2]}"] if g else ["--", path.name])).partition("\t")
    return subject or None, g and sha and f"https://github.com/{g[0]}/commit/{sha}"

def levels(date, goals):
    """Appends a row for each Floor and Target changed since the ledger last saw it, and a seed row for one it never saw; returns the changes."""
    last = {(r["loop"], r["kind"]): r["new"] for r in map(json.loads, filter(str.strip, lines(C["levels"])))}
    rows, changed = [], []
    for loop, g, parent in goals:
        for kind, f in (("floor", g["charter_file"]), ("target", g["orders_file"])):
            new, old = g[kind], last.get((loop, kind))
            if not new or new == old: continue
            row = {"date": date, "loop": loop, "kind": kind, "new": new}
            if old:
                reason, link = commit(f)
                row = {"date": date, "loop": loop, "about": loop, "from": parent, "to": "you", "kind": kind, "old": old, "new": new,
                       "subject": f"{kind.title()} {said(old)} -> {said(new)}" + (f": {reason}" if reason else ""), "link": link}
                changed.append(row)
            rows.append(row)
    if rows:
        with open(C["levels"], "a") as out: out.write("".join(json.dumps(r) + "\n" for r in rows))
    return changed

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
    r, goals = candidates()
    if "--record" in sys.argv: r["recorded"], r["changed"] = record(r), levels(r["date"], goals)
    if "--json" in sys.argv: print(json.dumps(r)); sys.exit()
    for c in r["candidates"]:
        if c["kind"] == "target": print(f"Target met {c['loop']} (supervisor): {c['value']} against {c['current']} at its {c['checkpoint']} checkpoint in {c['file']}: `{c['from']}`")
        else: print(f"Floor raise {c['loop']} (parent {c['parent']}): {c['current']} -> {c['proposed']} from weeks " + ", ".join(str(w["value"]) for w in c["weeks"])
                    + f" in {c['file']}: `{c['from']}` -> `{c['to']}`" + (f" ({c['note']})" if "note" in c else ""))
    if not r["candidates"]: print("no ratchet candidates")
