#!/usr/bin/env bash
# Checks fleet/code_read.py, code health: which repos a project has, each DORA metric's rule (deploys and direct pushes,
# lead time, change failure with its pending week, time to restore or not measured), hotspots with their undone changes,
# the factory numbers (first-pass A from the first Grade comment, open founder PRs, CI on main, loop cost per merge, merges
# a loop opened), one reading a day, the builder's code dataset, and that no Good, KPI or improver reader touches it.
# Made-up GitHub and git rows only.
# Usage: tests/code.test.sh   Needs bash and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-12-04T10:00:00 TZ=Europe/Amsterdam
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
cat > "$D/fleet.json" <<EOF
{"waiting": {"github": {"owner": "me"}}, "codebases": {"Blog": [], "Ops": ["me/kit"]},
 "incidents": {"Shop": "printf '[{\"opened_at\": \"2026-11-30 10:00:00\", \"resolved_at\": \"2026-11-30 12:00:00\"}, {\"opened_at\": \"2026-12-02T10:00:00Z\", \"resolved_at\": null}]'"}}
EOF
export FLEET_CONFIG=$D/fleet.json CODE_FIXTURE=$D/gh.json
python3 - "$D" <<'PY'
import json, sys
d = sys.argv[1]
# merged PRs into main, days before 2026-12-04 10:00 local (09:00Z)
pr = lambda n, merged, first, made=None, grades=(), state="SUCCESS", base="main", head="fix/x": {
    "number": n, "createdAt": made or first, "mergedAt": merged, "baseRefName": base, "headRefName": head,
    "commits": {"nodes": [{"commit": {"authoredDate": first}}]}, "mergeCommit": {"oid": f"m{n}", "statusCheckRollup": state and {"state": state}},
    "comments": {"nodes": [{"body": "looks fine"}] + [{"body": f"**Grade: {g}**\n\nwhy"} for g in grades]}}
c = lambda sha, at, msg, files: {"sha": sha, "date": at, "message": msg, "files": files}
json.dump({
  "prs": {"me/shop": [
      pr(1, "2026-12-03T09:00:00Z", "2026-12-03T07:00:00Z", grades="BA", head="ops/2026-12-03-report"),  # window 0, lead 2h, first grade B; a loop's branch
      pr(2, "2026-12-02T09:00:00Z", "2026-12-02T08:00:00Z", grades="A", state="FAILURE", head="claude/sad-x"),  # window 0, lead 1h; a session
      pr(3, "2026-11-25T09:00:00Z", "2026-11-25T05:00:00Z", grades="A", state="PENDING"),               # window 1, lead 4h, fixed by #5
      pr(4, "2026-11-24T09:00:00Z", "2026-11-24T08:00:00Z", grades="X", state=None),                    # window 1, reverted
      pr(6, "2026-11-20T09:00:00Z", "2026-11-20T08:00:00Z"),                                              # window 2
      pr(7, "2026-11-20T09:00:00Z", "2026-11-20T08:00:00Z", base="next"),                                # another base: not a deploy
      pr(8, "2026-09-01T09:00:00Z", "2026-09-01T08:00:00Z")],                                            # older than 12 weeks: no window
    "me/kit": [pr(1, "2026-11-30T09:00:00Z", "2026-11-30T08:00:00Z", head="seo-pages"),     # Shop's loop prefix: a session here
               pr(2, "2026-11-29T09:00:00Z", "2026-11-29T08:00:00Z", head="executor/2026-11-29")]},  # a General loop's
  "open": {"me/shop": [{"number": 9, "createdAt": "2026-11-20T09:00:00Z"}, {"number": 10, "createdAt": "2026-12-03T09:00:00Z"}], "me/kit": []},
  "commits": {"me/shop": [
      c("m1", "2026-12-03T09:00:00Z", "one (#1)", ["src/a.ts"]),
      c("m2", "2026-12-02T09:00:00Z", "two (#2)", ["src/a.ts", "docs/x.md"]),
      c("d1", "2026-12-01T09:00:00Z", "report", ["docs/r.md"]),                                     # direct push, window 0
      c("m5", "2026-11-26T09:00:00Z", "Fix the footer #3 broke (#5)", ["src/a.ts"]),                 # a PR squash: not direct
      c("m3", "2026-11-25T09:00:00Z", "three (#3)", ["src/a.ts", "src/b.ts"]),
      c("r4", "2026-11-24T12:00:00Z", 'Revert "four (#4)"\n\nThis reverts #4.', ["src/b.ts"]),     # direct, window 1
      c("m4", "2026-11-24T09:00:00Z", "four (#4)", ["src/b.ts"]),
      c("m6", "2026-11-20T09:00:00Z", "six (#6)", ["src/c.ts"])]}}, open(f"{d}/gh.json", "w"))
rows = [{"loop": "shop-ops", "project": "Shop", "scope": "Shop", "charter": "https://github.com/me/shop/blob/main/OPS.md", "branch": "ops/"},
        {"loop": "shop-seo", "project": "Shop", "scope": "Shop", "charter": "https://github.com/me/shop/blob/main/SEO.md", "branch": "seo-, growth/"},
        {"loop": "blog", "project": "Blog", "scope": "Blog", "charter": "https://github.com/me/blog/blob/main/B.md"},
        {"loop": "both-a", "project": "Kit", "scope": "Kit", "charter": "https://github.com/me/notes/blob/main/A.md"},
        {"loop": "both-b", "project": "Shop", "scope": "Shop", "charter": "https://github.com/me/notes/blob/main/B.md"},
        {"loop": "local", "project": "Kit", "scope": "Kit", "charter": "~/kit/K.md"},
        {"loop": "executor", "project": "", "scope": "General", "charter": "~/ops/E.md", "branch": "executor/"}]
json.dump(rows, open(f"{d}/rows.json", "w"))
with open(f"{d}/runs.jsonl", "w") as f:  # 6.00 within 28 days; 99.00 before them
    for r in [{"loop": "shop-ops", "date": "2026-12-03T10:00:00", "secs": 7200, "cost": 6.0},
              {"loop": "shop-seo", "date": "2026-11-01T10:00:00", "secs": 60, "cost": 99.0},
              {"loop": "shop-ops", "date": "2026-12-03T11:00:00", "check": "pass"}]: f.write(json.dumps(r) + "\n")
PY
python3 - "$D" > "$D/said.json" <<'PY'
import json, os, sys, datetime as dt
d = sys.argv[1]
cfg = json.load(open(f"{d}/fleet.json")); cfg["ledger"] = f"{d}/runs.jsonl"; json.dump(cfg, open(f"{d}/fleet.json", "w"))
sys.path.insert(0, "fleet")
import code_read
from fleet import clock
rows = json.load(open(f"{d}/rows.json"))
res = code_read.read(rows, clock())
bare = code_read.read([{k: v for k, v in r.items() if k != "branch"} for r in rows], clock())
spelled = code_read.read([{**r, "project": r["project"].lower()} for r in rows], clock())["repos"]["me/shop"]["factory"]["by_loop"]
mapped = code_read.repos(rows)
code_read.C["codebases"] = {**cfg["codebases"], "Ops": ["me/kit", "me/gone", "me/never"]}
code_read.fixture["fail"] = ["me/gone", "me/never"]
kept = code_read.read(rows, clock(), {"me/gone": {**res["repos"]["me/kit"], "as_of": "2026-11-01"}})["repos"]
print(json.dumps({"repos": mapped, "res": res, "nobranch": bare["repos"]["me/shop"]["factory"]["by_loop"], "spelled": spelled,
                  "kept": [kept["me/gone"]["as_of"], "me/never" in kept]}))
PY
get() { python3 -c "import json, sys; r = json.load(open('$D/said.json')); print(json.dumps($1))"; }
S='r["res"]["repos"]["me/shop"]'
expect "a project's repos are its charters' less a shared one; config replaces a list, [] drops it" \
  '[ "$(get "r[\"repos\"]")" = '"'"'{"Blog": [], "Shop": ["me/shop"], "Ops": ["me/kit"]}'"'"' ]'
expect "deploys: PRs merged into the default branch a 7-day window, newest first, another base left out" \
  '[ "$(get "$S[\"deploys\"][:4]")" = "[2, 2, 1, 0]" ]'
expect "the headline deploys are the last 4 windows' average" '[ "$(get "$S[\"now\"][\"deploys\"]")" = 1.2 ]'
expect "direct: commits on main that are no PR's merge or squash" '[ "$(get "$S[\"direct\"][:3]")" = "[1, 1, 0]" ]'
expect "lead time: first commit to merge, median hours a window" '[ "$(get "$S[\"lead\"][:3]")" = "[1.5, 2.5, 1.0]" ]'
expect "change failure: a reverted and a fixed of 2 merges; the newest window is pending" \
  '[ "$(get "$S[\"failure\"][:3]")" = "[null, 1.0, 0.0]" ]'
expect "the headline failure counts only merges whose 7 days have passed" '[ "$(get "$S[\"now\"][\"failure\"]")" = 0.667 ]'
expect "the undone PRs and how" '[ "$(get "$S[\"undone\"]")" = '"'"'[{"pr": 3, "kind": "fixed"}, {"pr": 4, "kind": "reverted"}]'"'"' ]'
expect "time to restore: the median of incidents that ended, a time with no zone as UTC; an open one counts, with no restore" \
  '[ "$(get "[$S[\"restore\"][0], $S[\"now\"][\"restore\"], $S[\"now\"][\"incidents\"], $S[\"now\"][\"open_incidents\"]]")" = "[2.0, 2.0, 2, 1]" ]'
expect "a project with no incident source isn't measured, never 0" '[ "$(get "[r[\"res\"][\"repos\"][\"me/kit\"][\"now\"][\"restore\"], r[\"res\"][\"repos\"][\"me/kit\"][\"now\"][\"incidents\"]]")" = "[null, null]" ]'
expect "hotspots: commits a file in 90 days, with those of an undone PR" \
  '[ "$(get "$S[\"hotspots\"][:2]")" = '"'"'[{"path": "src/a.ts", "changes": 4, "undone": 1}, {"path": "src/b.ts", "changes": 3, "undone": 2}]'"'"' ]'
expect "first-pass A reads each PR's first Grade comment, not its last" '[ "$(get "[$S[\"factory\"][\"first_a\"], $S[\"factory\"][\"graded\"]]")" = "[0.5, 4]" ]'
expect "open founder PRs and the oldest one's age" '[ "$(get "[$S[\"factory\"][\"open_x\"], $S[\"factory\"][\"oldest_x_days\"]]")" = "[2, 14]" ]'
expect "CI on main: passed of those with a finished state" '[ "$(get "[$S[\"factory\"][\"ci\"], $S[\"factory\"][\"ci_of\"]]")" = "[0.667, 3]" ]'
expect "loop cost per merge: the project's 28-day loop cost over its merges" '[ "$(get "$S[\"factory\"][\"cost_per_merge\"]")" = 1.2 ]'
expect "loops vs sessions: a merge is a loop's when its head branch starts with the Branch prefix of a loop of its project or General" '[ "$(get "[$S[\"factory\"][\"by_loop\"], r[\"res\"][\"repos\"][\"me/kit\"][\"factory\"][\"by_loop\"]]")" = "[0.2, 0.5]" ]'
expect "another project's loop prefix is a session's here" '[ "$(get "r[\"res\"][\"repos\"][\"me/kit\"][\"factory\"][\"sessions\"]")" = '"'"'"seo- 1"'"'"' ]'
expect "the sessions' branch prefixes are listed, most first" '[ "$(get "$S[\"factory\"][\"sessions\"]")" = '"'"'"fix/ 3, claude/ 1"'"'"' ]'
expect "a project whose loops logged no cost shows none, never \$0" '[ "$(get "r[\"res\"][\"repos\"][\"me/kit\"][\"factory\"][\"cost_per_merge\"]")" = null ]'
expect "a project spelled another way than its scope keeps its loops' prefixes" '[ "$(get "r[\"spelled\"]")" = 0.2 ]'
expect "with no Branch cell in the registry there is no loop share" '[ "$(get "r[\"nobranch\"]")" = null ]'
expect "a repo that fails to read keeps its last reading; one that never read is left out" '[ "$(get "r[\"kept\"]")" = '"'"'["2026-11-01", false]'"'"' ]'
expect "a repo with no checkout reads no git: no change failure, no direct pushes" '[ "$(get "[r[\"res\"][\"repos\"][\"me/kit\"][\"git\"], r[\"res\"][\"repos\"][\"me/kit\"][\"now\"][\"failure\"], r[\"res\"][\"repos\"][\"me/kit\"][\"now\"][\"direct\"]]")" = "[false, null, null]" ]'

# one reading a day, and the builder's dataset reads it
cd fleet
first=$(python3 -c "import json, code_read; from fleet import clock; print(code_read.daily(json.load(open('$D/rows.json')), clock())['date'])")
rm "$D/gh.json"  # a second read today would fail without the fixture: it must come from the ledger
again=$(env -u CODE_FIXTURE python3 -c "import json, code_read; from fleet import clock; print(code_read.daily(json.load(open('$D/rows.json')), clock())['date'])" 2>&1)
cd ..
expect "a day is read once and recorded" '[ "$first" = 2026-12-04 ] && [ "$again" = 2026-12-04 ] && [ "$(wc -l < "$D/code.jsonl" | tr -d " ")" = 1 ]'
env -u CODE_FIXTURE python3 - "$D" > "$D/rows.out" <<'PY'
import json, sys
sys.path.insert(0, "fleet")
from fleet import code, clock
rows = [{**r, "scope": r["scope"]} for r in json.load(open(f"{sys.argv[1]}/rows.json"))]
print(json.dumps(code(rows, clock())))
PY
expect "the code dataset: a row a repo and a row a hotspot, all with the same columns, every cell a scalar" \
  "python3 -c \"import json; r = json.load(open('$D/rows.out')); assert {x['kind'] for x in r} == {'repo', 'hotspot'}; assert len({tuple(x) for x in r}) == 1; assert all(not isinstance(v, (list, dict)) for x in r for v in x.values())\""
expect "a 12-week series is a comma line, oldest first, blank where unmeasured" \
  "python3 -c \"import json; r = [x for x in json.load(open('$D/rows.out')) if x['kind'] == 'repo' and x['repo'] == 'me/shop'][0]; assert r['failure_weeks'].endswith(',0.0,1.0,'), r['failure_weeks']; assert r['deploys_weeks'].endswith(',1,2,2'); assert r['undone_prs'] == '#3 fixed, #4 reverted'\""
# health, never a goal: no Good, KPI, ratchet, signal or improver reader reads the code ledger or code_read
expect "no Good, KPI or improver path reads code health" "! grep -lE 'code_read|C\\[\"code\"\\]|code\\.jsonl' fleet/improve_read.py fleet/ratchet.py fleet/signal_read.py improver/check.py >/dev/null"
expect "the code ledger writes no good: line" "! grep -q 'good' $D/code.jsonl"
exit $fail
