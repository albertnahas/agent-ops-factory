#!/usr/bin/env python3
"""Retries a loop's failed run once its cause has cleared, no model, so nobody has to ask for it. Run it every half hour.
A loop's latest run failed when its last check failed, or, with no check after it, its last Claude run crashed. Why it failed
(the kit's claude-run logs a failed run's `reason`) decides when it is tried again:
  - quota: after the limit resets (`resets_at`), and never before the latest reset any run logged, as none can run until then;
  - overloaded, network, crash (and an older crash that logged no reason): at its next quiet moment, a quarter of an hour on;
  - content (Claude finished, hit a turn or budget cap, or never ran, and the check failed): only after a fix lands, a code file beside the loop's
    runner or its check changed on disk after the failure. Ordering the fix is enough; the retry follows it.
A retry happens only while that run's slot is still due: no scheduled run since the failure, the next one over an hour
away and past halfway from the failed slot (a daily loop fixed the next morning waits for that day's run), nothing of the fleet running now, one per tick, at most 2 a slot and 1 a failed run. Only loops
reruns.json (beside fleet.json's `home`, or its `reruns` key) gives {"rerun": "safe"} are retried; no file, no retries. It's
the kit's format, which its bin/wake reads too, and a file outside the registry so runs can be kept from editing it. A rerun
runs the loop's normal runner, so its locks, dedupe and check apply, and `safe` says a rerun can't double a post, upload or email. A paused loop (job unloaded, or `status:` other than active in its
charter) is left alone. A Mac loop is rerun with `launchctl kickstart`; a cloud routine gets a queue line (`--routines`),
since nothing without a model can run one. Each retry is a `fleet-retry` check line in the ledger with `retried`,
`retry_of` (the failed run's date) and `reason`. Once a day it also logs its own check through the kit's ops-check.
Usage: retry.py            one tick: retry what is due, print what it did, exit 0
       retry.py --dry-run  print each failed loop and what would happen to it, change nothing
       retry.py --check    exit 1 when a retry has been due over an hour and not done
       retry.py --routines print one queue line per failed cloud routine to rerun"""
import datetime as dt, json, os, re, subprocess, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, check_of, clock, failed, fires, goal, launchd_jobs, lines, memo_checkouts, nth, snapshot, table, when

NAME = "fleet-retry"
QUIET = dt.timedelta(minutes=15)   # a crash or overload is tried again no sooner than this
AHEAD = dt.timedelta(hours=1)      # the next scheduled run is this close, or half its gap from the failed slot: let it do the work
LATE = dt.timedelta(hours=1)       # --check: a retry due this long and not done is a failure
CAP = 2                            # retries a slot
CODE = {".sh", ".bash", ".zsh", ".py", ".mjs", ".js", ".cjs", ".ts", ".rb"}

def ledger(now):
    """Ledger lines by loop up to now, oldest first, with their dates parsed (FLEET_NOW replays a past time)."""
    by = {}
    for l in lines(C["ledger"]):
        try: r = json.loads(l)
        except ValueError: continue
        if isinstance(r, dict) and isinstance(r.get("loop"), str) and (d := when(r.get("date"))) and d <= now:
            by.setdefault(r["loop"], []).append({**r, "at": d, **({"reason": str(r["reason"])} if r.get("reason") is not None else {})})
    for rs in by.values(): rs.sort(key=lambda r: r["at"])
    return by

def failure(rs):
    """The loop's latest run, when it failed: (when, reason, resets_at), else None. A failed check is the run's failure; the
    Claude run before it, since the check before that, says whether Claude crashed (its reason) or finished (content)."""
    if not rs: return None
    last = rs[-1]
    if "check" in last:
        if last["check"] == "pass": return None
        before = [r for r in rs[:-1] if "check" not in r]
        prev = next((r["at"] for r in reversed(rs[:-1]) if "check" in r), dt.datetime.min)
        run = before[-1] if before and before[-1]["at"] > prev else None
    elif failed(last): run = last
    else: return None
    if run and failed(run) and not str(run.get("subtype")).startswith("error_max"):  # a turn or budget cap its owner set needs a fix, not a rerun
        return run["at"], run.get("reason") or "crash", when(run.get("resets_at"))
    return last["at"], "content", None

def decide(fail, now, spec, retried, blocked, fixed, busy):
    """What to do with one failed run: ('retry', why), ('wait', why) or ('skip', why). fail is failure()'s tuple; spec the
    loop's schedule; retried the dates of its earlier retries' failed runs (retry_of) and when each ran; blocked the latest
    limit reset any run logged; fixed when a fix landed after the failure (None if none); busy whether a fleet job runs now."""
    at, reason, resets = fail
    if not spec: return "skip", "no schedule to tell a slot by"
    slot, since = nth(fires(spec, at, -1), 0), nth(fires(spec, at, 1), 0)
    if since and since <= now: return "skip", "a scheduled run came since"
    if any(of == at for of, _ in retried): return "skip", "retried already"
    if slot and sum(ran >= slot for _, ran in retried) >= CAP: return "skip", f"{CAP} retries this slot"
    if reason == "content":
        if not fixed: return "wait", "a fix: the check failed on content"
        moment = fixed
    else: moment = resets if reason == "quota" and resets else at + QUIET
    moment = max(moment, blocked or moment)
    if now < moment: return "wait", f"{reason} until {moment:%d %b %H:%M}"
    upcoming = nth(fires(spec, now, 1), 0)
    if upcoming and upcoming - now < max(AHEAD, (upcoming - (slot or at)) / 2): return "skip", f"its next run at {upcoming:%d %b %H:%M} comes first"
    if busy: return "wait", "a quiet moment: another loop is running"
    return "retry", reason + (f", fixed {fixed:%d %b %H:%M}" if reason == "content" else f", reset {resets:%H:%M}" if resets else "")

def fix_landed(loop, job, since):
    """When a code file beside the loop's runner, or its check, last changed, if after `since`."""
    files = [check_of(loop)] + ([f for f in job["runner"].parent.iterdir() if f.suffix in CODE or f == job["runner"]] if job and job.get("runner") else [])
    t = max((dt.datetime.fromtimestamp(f.stat().st_mtime).replace(microsecond=0) for f in files if f and f.is_file()), default=None)
    return t if t and t > since else None

def paused(reg, roots):
    """True when the loop's charter says `status:` anything but active."""
    m = re.search(r"^status:[ \t]*(\S+)", goal(reg, roots)["text"], re.M)
    return bool(m) and m.group(1).lower() != "active"

def registry():
    """The registry's rows, and the loops reruns.json marks safe to rerun."""
    md = C["registry"].read_text() if C["registry"].is_file() else ""
    reruns = json.loads(C["reruns"].read_text()) if C["reruns"].is_file() else {}
    return table(md, "Registry", "Loop")[0], {loop for loop, r in reruns.items() if r.get("rerun") == "safe"}

def log(entry):
    with C["ledger"].open("a") as f: f.write(json.dumps({"loop": NAME, "date": clock().isoformat(), **entry}) + "\n")

def plan(by, now):
    """Every Mac loop marked safe whose latest run failed, with what to do about it, oldest failure first."""
    rows, safe = registry()
    jobs = launchd_jobs()
    mac = {r["Loop"].strip("`"): r for r in rows if r.get("Runtime", "").startswith("mac")}
    busy = any(jobs[l]["running"] for l in {r.get("Job", "").strip("`") for r in mac.values()} if l in jobs)
    blocked = max(filter(None, (when(r.get("resets_at")) for rs in by.values() for r in rs)), default=None)
    retried = {}
    for r in by.get(NAME, []):
        if isinstance(r.get("retried"), str) and when(r.get("retry_of")): retried.setdefault(r["retried"], []).append((when(r["retry_of"]), r["at"]))
    out, roots = [], None
    for loop, reg in mac.items():
        fail = loop.casefold() in safe and failure(by.get(loop, []))
        if not fail: continue
        label = reg.get("Job", "").strip("`"); job = jobs.get(label)
        if not job or not job["loaded"]: out.append((fail, loop, label, ("skip", "paused: its job isn't loaded"))); continue
        if job["running"]: out.append((fail, loop, label, ("wait", "it is running now"))); continue
        verdict = decide(fail, now, job["spec"], retried.get(loop, []), blocked, fix_landed(loop, job, fail[0]) if fail[1] == "content" else None, busy)
        if verdict[0] == "retry":
            roots = memo_checkouts() if roots is None else roots
            if paused(reg, roots): verdict = ("skip", "paused: its charter's status isn't active")
        out.append((fail, loop, label, verdict))
    return sorted(out, key=lambda o: o[0][0])

def tick(dry):
    now = clock(); by = ledger(now)
    for fail, loop, label, (what, why) in plan(by, now):
        if dry: print(f"{loop}: failed {fail[0]:%d %b %H:%M} ({fail[1]}): {what}, {why}")
        if dry or what != "retry": continue
        k = subprocess.run(["launchctl", "kickstart", f"gui/{os.getuid()}/{label}"], capture_output=True, text=True)
        log({"check": "pass" if k.returncode == 0 else "fail", "retried": loop, "retry_of": fail[0].isoformat(), "reason": fail[1],
             "detail": f"reran {loop}: {why}" if k.returncode == 0 else f"couldn't rerun {loop}: {(k.stderr or k.stdout).strip()[:200]}"})
        print(f"{loop}: reran ({why})" if k.returncode == 0 else f"{loop}: kickstart failed")
        break  # one a tick: the next waits for a quiet moment
    if not dry and not any(r["at"].date() == now.date() and "retried" not in r for r in by.get(NAME, [])):
        env = {**os.environ, "AGENT_OPS_DIR": str(C["ledger"].parent), "OPS_LOOP": NAME}
        subprocess.run([str(C["kit"] / "bin/ops-check"), "-l", NAME, "--", sys.executable, __file__, "--check"], env=env, stdout=subprocess.DEVNULL)

def check():
    """Fails when a retry has been due over an hour and none ran in that hour. One a tick, a quiet moment first: a loop
    queued behind another's retry isn't overdue while retries go on."""
    now = clock(); by = ledger(now)
    if any(r["at"] > now - LATE and "retried" in r for r in by.get(NAME, [])): return print("retries ran in the last hour") or 0
    late = [(loop, why) for fail, loop, _, (what, why) in plan(by, now - LATE) if what == "retry"]
    print("; ".join(f"{l}: retry due over an hour ago ({w})" for l, w in late) or "no retry overdue")
    return 1 if late else 0

def routines():
    """A queue line for each cloud routine marked safe whose last run failed, unless its next run is near."""
    rows, safe = registry()
    _, cloud, _ = snapshot()
    now = clock()
    for reg in rows:
        loop, job = reg["Loop"].strip("`"), reg.get("Job", "").strip("`")
        name, r = job.removeprefix("routine:"), cloud.get(job.removeprefix("routine:")) if job.startswith("routine:") else None
        if not r or loop.casefold() not in safe or not r["enabled"] or r["last_status"] != "failed" or not r["id"]: continue
        nxt, ended = r["next_run_at"], r["last_finished_at"] and r["last_finished_at"].isoformat()
        if nxt and nxt - now < AHEAD: continue
        print(f"{now:%Y-%m-%d} | retry | rerun routine {name} ({r['id']}): its run that ended {ended} failed | chief"
              f" | run it once now with RemoteTrigger (action run, id {r['id']}), unless its next run ({nxt and nxt.isoformat() or 'none'}) has come"
              f" | its last run after {ended} succeeded | agent")

if __name__ == "__main__":
    arg = sys.argv[1:2]
    if arg == ["--check"]: sys.exit(check())
    if arg == ["--routines"]: routines(); sys.exit(0)
    if arg not in ([], ["--dry-run"]): print(__doc__, file=sys.stderr); sys.exit(2)
    tick(arg == ["--dry-run"])
