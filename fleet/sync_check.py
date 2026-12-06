#!/usr/bin/env python3
"""Outcome check for SYNC.md: the receipt names the seven uploads, is no older than the data files fleet.py wrote (so the
dashboard shows what the builder holds), carries the page it published, records no failed kit pull, the cloud snapshot was
taken in the same run, the Apply step ran in it, and no action row from the page has waited over 24 hours."""
import hashlib, json, subprocess, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, clock, when

D = C["out"]
rec = json.loads((D / "receipt.json").read_text()) if (D / "receipt.json").exists() else {}
snap = json.loads((D / "cloud.json").read_text()) if (D / "cloud.json").exists() else {}
at = (t := when(rec.get("at"))) and t.timestamp() or 0
page = hashlib.sha256((Path(__file__).resolve().parent / "dashboard/index.html").read_bytes()).hexdigest()
bad = []
DATA = ("loops", "waiting", "changes", "questions", "talk", "costs", "code")
if set(rec.get("blobs", {})) != set(DATA): bad.append("receipt lacks the seven uploads")
if at < int(max((D / f"{f}.json").stat().st_mtime for f in DATA)): bad.append("data files changed after the last upload")
if any(isinstance(v, (list, dict)) for f in DATA for r in json.loads((D / f"{f}.json").read_text())["rows"] for v in r.values()):
    bad.append("a data file has a cell that isn't a scalar, which claude.ai can't draw")
if rec.get("page") != page: bad.append("the dashboard runs an older page than the kit's")
if rec.get("kit_pull"): bad.append(f"the kit didn't update: {rec['kit_pull']}")
if not (t := when(snap.get("at"))) or abs(at - t.timestamp()) > 3600:
    bad.append(f"cloud snapshot from {(snap.get('at') or 'never')[:16]}, not this run")
if any(set(r) != {"id", "name", "enabled", "cron", "next_run_at", "last_status", "last_finished_at"} for r in snap.get("routines", [])):
    bad.append("cloud snapshot not in the fleet.py shape")
acts, done = (json.loads((D / f).read_text()) if (D / f).exists() else None for f in ("actions.json", "applied.json"))
if acts is None or abs(at - (D / "actions.json").stat().st_mtime) > 3600: bad.append("the Apply step didn't run this run")
elif old := [a for a in acts if a.get("id") not in (done or {}) and (t := when(a.get("at"))) and (clock() - t).total_seconds() > 86400]:
    bad.append(f"{len(old)} of the page's actions waited over 24 hours: run fleet.py --apply by hand and read what it says")
print("; ".join(bad) or f"dashboard synced at {rec['at'][:16]}, {len(snap.get('routines', []))} routines")
if at:  # Good: hours the oldest registry change the dashboard doesn't show yet has waited; silent if git can't be read
    try:
        g = subprocess.run(["git", "-C", str(C["registry"].parent), "log", "--format=%cI", "--", C["registry"].name], capture_output=True, text=True, check=True).stdout.split()
        new = [t for t in map(when, g) if t and t.timestamp() > at]
        print(f"good: {(clock() - min(new)).total_seconds() / 3600 if new else 0:.1f} lower")
    except (OSError, subprocess.CalledProcessError): pass
sys.exit(1 if bad else 0)
