#!/usr/bin/env python3
"""Fold pass, no model (consolidate/CONSOLIDATE.md, "Fold pass"): which rule file is due, and the proof a fold did its job.
  fold.py [--json]              the files under `fold.files` in fleet.json (a path, or {"path", "merge": false} for a repo
                                whose own PR sweep grades and merges), each with its size, last fold and growth since,
                                and `due`: the one grown most since its last fold (never folded counts from zero), none
                                folded in the last `fold.days` (default 7), and `reports`, the folder for each run's
                                dated report (`fold.reports`, default fold/ in home). A dry run: it writes nothing.
  fold.py --record PATH BYTES   after a passing check, keep today and the file's new size in `fold.state` (default
                                fold.json in home), so the next pick counts growth from here.
  fold.py check PATH BASE REPORT
                                PATH as it is now against PATH and its archive (<stem>.archive.md beside it) at git
                                revision BASE, so the run can't touch what it's judged against. Passes when REPORT names
                                the file and either the file is unchanged and REPORT says `Nothing folded:` with why, or
                                check.py proves every old line is in the file or the archive, the archive only grew and has
                                a `## Folded YYYY-MM-DD` heading for today, every table line (`|`) is unchanged, the file
                                is smaller, and REPORT carries the fresh reviewer's `Reviewer:` line."""
import datetime as dt, json, re, subprocess, sys, tempfile
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "fleet"))
from fleet import C, clock, tilde

FOLD, HERE = {"files": [], "days": 7}, Path(__file__).resolve().parent
rules = {**FOLD, **C.get("fold", {})}
state = Path(rules.get("state", C["home"] / "fold.json")).expanduser()

def read():
    seen, today = (json.loads(state.read_text()) if state.exists() else {}), clock().date()
    files = []
    for f in rules["files"]:
        f = f if isinstance(f, dict) else {"path": f}
        p = Path(f["path"]).expanduser()
        last, size = seen.get(tilde(p), {}), p.stat().st_size if p.is_file() else 0
        files.append({"path": tilde(p), "file": str(p), "merge": f.get("merge", True), "bytes": size, "folded": last.get("date"), "grown": size - last.get("bytes", 0)})
    resting = lambda f: f["folded"] and (today - dt.date.fromisoformat(f["folded"])).days < rules["days"]
    ready = sorted((f for f in files if f["bytes"] and f["grown"] > 0 and not resting(f)), key=lambda f: (-f["grown"], f["path"]))
    return {"date": today.isoformat(), "days": rules["days"], "reports": str(Path(rules.get("reports", C["home"] / "fold")).expanduser()), "state": str(state), "files": files, "due": ready[0] if ready else None}

def check(path, base, report):
    path, report, today = Path(path).expanduser().resolve(), Path(report).expanduser(), clock().date().isoformat()
    git = lambda *a: subprocess.run(["git", "-C", str(path.parent), *a], capture_output=True, text=True)
    top = Path(git("rev-parse", "--show-toplevel").stdout.strip())
    archive = path.with_name(path.stem + ".archive.md")
    at_base = lambda p: git("show", f"{base}:{p.relative_to(top)}").stdout
    old, new, text = at_base(path), path.read_text(), report.read_text() if report.is_file() else ""
    if not old: return [f"{tilde(path)} isn't in git at {base}, so there is nothing to judge the fold against"], ""
    bad = [] if path.name in text else [f"no report at {tilde(report)} naming {path.name}"]
    if new == old:
        bad += [] if (archive.read_text() if archive.exists() else "") == at_base(archive) else [f"the file is unchanged but {archive.name} changed"]
        return bad + ([] if "Nothing folded:" in text else ["the file is unchanged and the report doesn't say `Nothing folded:` with why"]), \
               f"nothing folded in {path.name}, {len(old.encode()) / 1024:.1f} KB"
    with tempfile.TemporaryDirectory() as t:
        (b := Path(t) / path.name).write_text(old); (ab := Path(t) / archive.name).write_text(at_base(archive) if archive.exists() else "")
        proof = lambda *a: subprocess.run([sys.executable, str(HERE / "check.py"), *map(str, a)], capture_output=True, text=True)
        moved = proof(b, path, archive)
        bad += [] if moved.returncode == 0 else [moved.stdout.strip() or moved.stderr.strip()]
        if ab.read_text().strip() and (grew := proof(ab, archive)).returncode: bad.append(f"archive: {grew.stdout.strip()}")
    table = lambda s: [l for l in s.splitlines() if l.lstrip().startswith("|")]
    if lost := [l for l in table(old) if l not in table(new)]: bad.append(f"{len(lost)} table lines changed, the first: {lost[0].strip()[:100]}")
    bad += [] if len(new.encode()) < len(old.encode()) else [f"the file grew or kept its size ({len(old.encode())} to {len(new.encode())} bytes)"]
    bad += [] if re.search(rf"^## Folded {today}\b", archive.read_text() if archive.exists() else "", re.M) else [f"{archive.name} has no `## Folded {today}` heading"]
    bad += [] if re.search(r"^\W*Reviewer:", text, re.M) else ["the report has no `Reviewer:` line from a fresh-context reviewer"]
    cut = (len(old.encode()) - len(new.encode())) / 1024
    return bad, f"folded {path.name}: {moved.stdout.strip()}; {cut:.1f} KB cut\ngood: {cut:.1f} higher"

if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["check"] and len(a) == 4:
        bad, ok = check(*a[1:])
        print("; ".join(bad) or ok); sys.exit(1 if bad else 0)
    if a[:1] == ["--record"] and len(a) == 3:
        seen = json.loads(state.read_text()) if state.exists() else {}
        seen[tilde(Path(a[1]).expanduser())] = {"date": clock().date().isoformat(), "bytes": int(a[2])}
        state.write_text(json.dumps(dict(sorted(seen.items())), indent=1) + "\n"); sys.exit()
    if set(a) - {"--json"}: sys.exit(__doc__)
    r = read()
    if a: print(json.dumps(r, indent=1)); sys.exit()
    for f in r["files"]: print(f"{f['bytes'] / 1024:6.1f} KB, grown {f['grown'] / 1024:5.1f} KB since {f['folded'] or 'never':10}  {f['path']}")
    print(f"due: {r['due']['path']}" if r["due"] else f"due: none (nothing grew, or each was folded in the last {r['days']} days)")
