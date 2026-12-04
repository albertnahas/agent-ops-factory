#!/usr/bin/env bash
# Checks fleet/revert_read.py: a commit within 7 days that names a graded PR counts it reverted (subject starts "revert") or
# fixed (subject has "fix"), its own squash commit, a later fix, a mere mention and #1 against #12 don't, --record writes one
# line a week, and the dashboard's Eval line reads it. Made-up GitHub rows only.
# Usage: tests/reverts.test.sh   Needs bash and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-12-04T10:00:00 TZ=Europe/Amsterdam
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo '{"waiting": {"github": {"owner": "me"}}}' > "$D/fleet.json"
export FLEET_CONFIG=$D/fleet.json REVERTS_FIXTURE=$D/gh.json
python3 - "$D" <<'PY'
import json, sys
pr = lambda repo, n, at: {"repository": {"nameWithOwner": f"me/{repo}"}, "number": n, "title": f"pr {n}", "closedAt": f"2026-11-{at}Z"}
c = lambda sha, at, msg: {"sha": sha, "date": f"2026-11-{at}Z", "message": msg}
json.dump({"merged": [pr("shop", 1, "17T10:00:00"), pr("shop", 12, "18T10:00:00"), pr("shop", 13, "19T10:00:00"),
                      pr("shop", 14, "20T10:00:00"), pr("blog", 5, "21T10:00:00"), pr("blog", 9, "22T23:30:00")],
           "commits": {"me/shop": [c("aaaaaaa1", "17T10:00:00", "pr 1 (#1)"),
                                   c("bbbbbbb2", "18T12:00:00", 'Revert "pr 12 (#12)"\n\nThis reverts #12.'),
                                   c("ccccccc3", "20T09:00:00", "Fix the footer #13 broke (#15)"),
                                   c("ddddddd4", "29T10:00:00", "fix #14 at last (#16)"),
                                   c("eeeeeee5", "21T10:00:00", "docs: see #14 (#17)")],
                       "me/blog": [c("fffffff6", "22T10:00:00", "Tidy #5 notes (#6)"),
                                   c("ggggggg7", "22T11:00:00", "Prefixes for #5 (#7)")]}}, open(f"{sys.argv[1]}/gh.json", "w"))
PY
out=$(python3 fleet/revert_read.py --json --record)
read -r week reverted fixed shop blog total <<< "$(python3 -c '
import json, sys
r = json.loads(sys.argv[1]); s = r["repos"]["shop"]; t = r["total"]
ids = lambda k: ",".join(str(p["pr"]) for p in s["prs"] if k in p)
print(r["week"], ids("reverted"), ids("fixed"), f"{s["merged"]}/{s["rate"]}", r["repos"]["blog"]["rate"], f"{t["merged"]}/{t["reverted"]}/{t["fixed"]}/{t["rate"]}")' "$out")"
expect "the cohort is the week before last" '[ "$week" = 2026-11-16 ]'
expect "a revert naming the PR counts it reverted, #1 is not #12" '[ "$reverted" = 12 ]'
expect "a fix naming the PR within 7 days counts it fixed" '[ "$fixed" = 13 ]'
expect "own squash, a fix after 7 days and a mention don't count" '[ "$shop" = 4/0.5 ]'
expect "a repo with nothing caught is 0, and prefix isn't a fix" '[ "$blog" = 0.0 ]'
expect "the total adds the repos, a merge past Sunday local midnight left out" '[ "$total" = 5/1/1/0.4 ]'
again=$(python3 fleet/revert_read.py --json --record)
expect "a recorded week isn't read again" '[ "$again" = '"'"'{"week": "2026-11-16", "recorded": false}'"'"' ]'
expect "--record writes one line a week" '[ "$(wc -l < "$D/reverts.jsonl" | tr -d " ")" = 1 ]'
line=$(cd fleet && python3 -c "from fleet import reverts; print(reverts()[0]['value'])")
expect "the dashboard's Eval line reads the latest week" '[ "$line" = "40% (1 reverted, 1 fixed, of 5), week of 2026-11-16 · highest shop 2 of 4" ]'
exit $fail
