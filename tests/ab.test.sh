#!/usr/bin/env bash
# Checks an A/B Order's reading: each run's arm comes from its start date's parity and must match the arm claude-run logged,
# days average their runs, and fleet/ab_read.py says B wins, A wins, no difference, too few or unreadable. Made-up ledger only.
# Usage: tests/ab.test.sh   Needs bash, jq and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-12-31T23:00:00
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo "{\"launch_agents\": \"$D/none\", \"tasks\": \"$D/none\"}" > "$D/fleet.json"
python3 - "$D/runs.jsonl" <<'PY'
import datetime as dt, json, sys
out = []
def day(loop, d, value, arm=None, check="pass", runs=1, extra=None, secs=600, at="09:00:00", run=None):
    """runs claude-run lines on day d, each followed by its check line; arm defaults to the one the day owes."""
    owed = "AB"[d.toordinal() % 2]
    for n in range(runs):
        end = dt.datetime.fromisoformat(f"{d}T{at}") + dt.timedelta(hours=n)
        run = {"loop": loop, "date": end.isoformat(), "subtype": "success", "secs": secs, "exit": 0, **(run or {})}
        if (arm or owed) != "-": run["arm"] = arm or owed
        out.append(run)
        out.append({"loop": loop, "date": (end + dt.timedelta(minutes=1)).isoformat(), "check": check, "value": value(owed), "better": "higher", **(extra or {})})
days = [dt.date(2026, 12, 1) + dt.timedelta(i) for i in range(14)]
for d in days:
    day("wins", d, lambda a: {"A": 10, "B": 20}[a] + d.day % 3, runs=2)       # B clearly higher, two runs a day
    day("flat", d, lambda a: 10 + d.day % 5)                                    # same either way
    day("worse", d, lambda a: {"A": 20, "B": 10}[a] + d.day % 3)                # A clearly higher
    day("broke", d, lambda a: {"A": 10, "B": 20}[a] + d.day % 3, check="fail" if "AB"[d.toordinal() % 2] == "B" else "pass")
    day("total", d, lambda a: 5, extra={"total": 100 + d.day})
    day("skip", d, lambda a: 10, arm="-" if d == days[3] else None)            # one run logged no arm
for d in days:
    if d in days[:6]: day("short", d, lambda a: 10)
    # a crashed run (usage limit) logs no arm and its check fails: still readable, and the failure counts against the pass rate of 4 Dec's arm, A
    day("crashed", d, lambda a: {"A": 10, "B": 20}[a] + d.day % 3, arm="-" if d == days[3] else None,
        check="fail" if d == days[3] else "pass", run={"exit": 1, "is_error": True} if d == days[3] else None)
    day("maxturns", d, lambda a: {"A": 10, "B": 20}[a] + d.day % 3, arm="-" if d == days[3] else None,
        run={"subtype": "error_max_turns"} if d == days[3] else None)  # ran out of turns before its arm line
    day("oldtotal", d, lambda a: {"A": 10, "B": 20}[a] + d.day % 3)                  # a total from before the window
    day("same", d, lambda a: {"A": 10, "B": 10.5}[a]) if d in days[:10] else None     # 5 days an arm, no spread at all
out.insert(0, {"loop": "oldtotal", "date": "2026-11-01T09:00:00", "check": "pass", "value": 3, "better": "higher", "total": 40})
# a run that starts before midnight and ends after it owes the arm of its start date
for d in days: day("midnight", d, lambda a: {"A": 10, "B": 20}[a] + d.day % 3, arm="AB"[(d - dt.timedelta(1)).toordinal() % 2], at="00:10:00", secs=1800)
open(sys.argv[1], "w").write("\n".join(json.dumps(r) for r in out) + "\n")
PY
r() { python3 fleet/ab_read.py "$1" 2026-12-01 2026-12-14 --json || true; }  # the exit code is checked on its own below
v() { r "$1" | jq -r .verdict; }
expect "B higher past the margin with no worse checks: B wins" "[ \"\$(v wins)\" = 'B wins' ]"
expect "two runs a day count as one day each" "r wins | jq -e '.arms.A.days == 7 and .arms.B.days == 7 and .runs == 28' >/dev/null"
expect "no gap: no difference" "[ \"\$(v flat)\" = 'no difference' ]"
expect "A higher past the margin: A wins" "[ \"\$(v worse)\" = 'A wins' ]"
expect "B higher but its checks failed more: no difference" "[ \"\$(v broke)\" = 'no difference' ]"
expect "a running total is unreadable" "[ \"\$(v total)\" = unreadable ] && r total | jq -e '.why | test(\"running total\")' >/dev/null"
expect "a run that logged no arm makes it unreadable and says which" "[ \"\$(v skip)\" = unreadable ] && r skip | jq -e '.why | test(\"2026-12-04.*no arm\")' >/dev/null"
expect "a run that crashed before its arm line still owes its day's arm, and its failed check counts" "[ \"\$(v crashed)\" != unreadable ] && r crashed | jq -e '.arms.A.pass_rate < 1 and .arms.B.pass_rate == 1' >/dev/null"
expect "a run that ran out of turns before its arm line is a crash too" "[ \"\$(v maxturns)\" != unreadable ]"
expect "a running total from before the window doesn't block it" "[ \"\$(v oldtotal)\" = 'B wins' ]"
expect "exactly 5 days an arm with no spread: any gap is real" "[ \"\$(v same)\" = 'B wins' ] && r same | jq -e '.margin == 0 and .arms.A.days == 5' >/dev/null"
expect "fewer than 5 days an arm: too few" "[ \"\$(v short)\" = 'too few' ]"
expect "a run owes the arm of the day it started, not the day it ended" "[ \"\$(v midnight)\" != unreadable ]"
expect "unreadable exits 1, a verdict exits 0" "! python3 fleet/ab_read.py skip 2026-12-01 2026-12-14 >/dev/null && python3 fleet/ab_read.py flat 2026-12-01 2026-12-14 >/dev/null"
expect "the plain output names the verdict and both arms" "python3 fleet/ab_read.py wins 2026-12-01 2026-12-14 | grep -q 'B wins' && python3 fleet/ab_read.py wins 2026-12-01 2026-12-14 | grep -q '^  B: 7 days'"
exit $fail
