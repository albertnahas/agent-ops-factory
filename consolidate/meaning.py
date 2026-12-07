#!/usr/bin/env python3
"""Meaning pass trigger, no model (consolidate/CONSOLIDATE.md, "Meaning pass"): which agent memory folder is due its weekly
read for memories that are stale, too broad, duplicated or easy to re-derive.
  folders: the folder of each index that `memory` in fleet.json globs, less those under `meaning.skip`, with `memories`, its
  memory files (every top-level .md but MEMORY.md, archive.md and topic-*.md), and `reviewed`, the date its last pass was done.
  due: none while a pass was done, or a meaning line closed, in the last `meaning.days`; else the folder with at least `meaning.min` memories that was
  reviewed longest ago (never first), most memories breaking a tie.
A pass is done when the done log beside the queue (`waiting.queue` in fleet.json) has a line of kind `meaning` whose item
starts with the folder's path (with ~ or in full) and whose outcome starts with "done". With --record those dates go into the state file
(`meaning.state`, default meaning.json in home), which keeps them when the done log is trimmed. Prints the folders and the
due one, or with --json {"date", "rules", "folders", "due", "recorded"}. Without --record it writes nothing: a dry run."""
import datetime as dt, fnmatch, glob, json, os, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "fleet"))
from fleet import C, cells, clock, tilde

MEANING = {"min": 10, "days": 7, "skip": []}

def done_dates(folders):
    """({folder: the newest date a done-log line of kind meaning says its pass was done}, the newest date any such line
    was closed, done or not, so a line closed as moot or dropped rests the trigger a week instead of refiling at once)."""
    q = C["waiting"].get("queue")
    log = Path(q.get("done", Path(q["path"]).expanduser().parent / "DONE.md")).expanduser() if q else None
    out, closed = {}, None
    for line in (log.read_text().splitlines() if log and log.exists() else []):
        c = cells(line, outer=False)
        if len(c) < 4 or c[1] != "meaning": continue
        closed = max(closed or "", c[0])
        if not c[3].lower().startswith("done"): continue
        named = os.path.expanduser(c[2].split(" ")[0]).rstrip("/")  # the item starts with the folder, ~ or full path
        for f in folders:
            if named == os.path.expanduser(f): out[f] = max(out.get(f, ""), c[0])
    return out, closed

def read(record=False):
    rules = {**MEANING, **C.get("meaning", {})}
    state = Path(rules.get("state", C["home"] / "meaning.json")).expanduser()
    skip = [os.path.expanduser(s) for s in rules["skip"]]
    paths = sorted({Path(p).parent for g in C.get("memory", []) for p in glob.glob(os.path.expanduser(g))})
    paths = [p for p in paths if not any(fnmatch.fnmatch(str(p), s) for s in skip)]
    count = lambda p: sum(f.name not in ("MEMORY.md", "archive.md") and not f.name.startswith("topic-") for f in p.glob("*.md"))
    folders = [{"path": tilde(p), "memories": count(p)} for p in paths]
    seen = json.loads(state.read_text()) if state.exists() else {}
    done, closed = done_dates([f["path"] for f in folders])
    new = {**seen, **{f: d for f, d in done.items() if d > seen.get(f, "")}}
    recorded = record and new != seen
    if recorded: state.write_text(json.dumps(dict(sorted(new.items())), indent=1) + "\n")
    for f in folders: f["reviewed"] = new.get(f["path"])
    today = clock().date()
    last = max([f["reviewed"] for f in folders if f["reviewed"]] + [closed or ""]) or None
    resting = last and (today - dt.date.fromisoformat(last)).days < rules["days"]
    ready = sorted((f for f in folders if f["memories"] >= rules["min"]), key=lambda f: (f["reviewed"] or "", -f["memories"], f["path"]))
    return {"date": today.isoformat(), "rules": {k: rules[k] for k in MEANING}, "folders": folders,
            "due": None if resting or not ready else ready[0], "recorded": bool(recorded)}

if __name__ == "__main__":
    args = sys.argv[1:]
    if set(args) - {"--json", "--record"}: sys.exit("usage: meaning.py [--json] [--record]")
    r = read("--record" in args)
    if "--json" in args: print(json.dumps(r, indent=1)); sys.exit()
    for f in sorted(r["folders"], key=lambda f: -f["memories"]):
        if f["memories"] >= r["rules"]["min"]: print(f"{f['memories']:4} memories, reviewed {f['reviewed'] or 'never':10}  {f['path']}")
    d = r["due"]
    print(f"due: {d['path']}" if d else f"due: none (a pass was done in the last {r['rules']['days']} days, or no folder has {r['rules']['min']} memories)")
