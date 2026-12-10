#!/usr/bin/env bash
# Checks each loop's latest achievement (fleet.py's win), which is only ever impact: the newest of a Target it met and a
# passing check that moved its Good the better way. Work done (a PR, a report, a line saying what a run did) is none, and so
# is a failed run; on one day a met Target beats a Good that moved; nothing older than 30 days counts; the link is the
# report of that day, else the Orders of a met Target. Made-up registry, charters and ledger only.
# Usage: tests/win.test.sh   Needs bash, jq, git and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-11-26T10:00:00
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" "$D/docs/orders" "$D/docs/reports" && export PATH="$D/bin:$PATH"
printf '#!/bin/sh\nexit 0\n' > "$D/bin/crontab" && chmod +x "$D/bin/crontab"
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo "{\"launch_agents\": \"$D/none\", \"tasks\": \"$D/none\"}" > "$D/fleet.json"
python3 - "$D" <<'PY'
import json, sys
d = sys.argv[1]
# loop: (Floor or None, [(date, check, detail, value, better)])
loops = {
    "failed":  (None, [("2026-11-25T09:00", "fail", "sent 3 emails", None, None)]),
    "idle":    (None, [("2026-11-25T09:00", "pass", "idle: no PR waiting", None, None), ("2026-11-24T09:00", "pass", "ig: nothing to post", None, None)]),
    "zero":    (None, [("2026-11-25T09:00", "pass", "0 fires in 14 days", None, None)]),
    "plain":   (None, [("2026-11-25T09:00", "pass", "good: 4 total\nsent 12 events, email sent", None, None)]),
    "ok":      (None, [("2026-11-25T09:00", "pass", "pass, newest report 2026-11-25", None, None)]),
    "repeat":  (None, [("2026-11-20T09:00", "pass", "queue valid", None, None), ("2026-11-21T09:00", "pass", "queue valid", None, None),
                       ("2026-11-22T09:00", "fail", "queue broken", None, None), ("2026-11-24T09:00", "pass", "queue valid", None, None),
                       ("2026-11-25T09:00", "pass", "queue valid", None, None)]),
    "old":     (None, [("2026-10-20T09:00", "pass", "shipped the guide", None, None)]),
    "newer":   (None, [("2026-11-19T09:00", "pass", None, 3, "higher"), ("2026-11-20T09:00", "pass", None, 8, "higher"),
                       ("2026-11-25T09:00", "pass", "wrote the weekly memo", 8, "higher")]),
    "gain":    (None, [("2026-11-24T09:00", "pass", "good: 3 higher", 3, "higher"), ("2026-11-25T09:00", "pass", "good: 5 higher", 5, "higher")]),
    "fell":    (None, [("2026-11-24T09:00", "pass", None, 5, "higher"), ("2026-11-25T09:00", "pass", "made 1 post", 4, "higher")]),
    "lower":   (None, [("2026-11-24T09:00", "pass", None, 10, "lower"), ("2026-11-25T09:00", "pass", None, 6, "lower")]),
    "failgain":(None, [("2026-11-24T09:00", "pass", None, 3, "higher"), ("2026-11-25T09:00", "fail", "late", 9, "higher")]),
    "floor":   ("at least 4 sales", [("2026-11-24T09:00", "pass", None, 3, "higher"), ("2026-11-25T09:00", "pass", None, 5, "higher")]),
    "sameday": (None, [("2026-11-25T08:00", "pass", "made 2 posts", 7, "higher"), ("2026-11-24T08:00", "pass", None, 5, "higher"),
                       ("2026-11-25T15:00", "pass", "checked again", None, None)]),
    "target":  (None, [("2026-11-24T09:00", "pass", None, 40, "higher"), ("2026-11-25T09:00", "pass", "sold 48", 48, "higher")]),
    "linked":  (None, [("2026-11-25T09:00", "pass", "report PR #494 for 2026-11-25 merged", None, None)]),
    "silent":  (None, []),
    "stale":   (None, [("2026-11-20T09:00", "pass", "shipped the fix", 3, "higher"), ("2026-11-25T21:00", "pass", None, 5, "higher")]),
    "routine": (None, [("2026-11-24T21:00", "pass", None, 3, "higher"), ("2026-11-24T23:00", "pass", "shipped the fix", None, None), ("2026-11-25T21:00", "pass", None, 5, "higher")]),
    "earlier": (None, [("2026-11-23T09:00", "pass", None, 1, "higher"), ("2026-11-24T09:00", "pass", "wrote the review", 2, "higher")]),
    "undated": (None, [("2026-11-20T09:00", "pass", "sold 3", None, None)]),
}
reg = ["## Registry", "", "| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by |", "|---|---|---|---|---|---|---|---|"]
runs = []
for loop, (floor, lines) in loops.items():
    reg.append(f"| {loop} | Shop | cloud | routine:{loop} | daily | `docs/{loop}.md` | | you |")
    mission = f"<!-- mission -->\n- **Floor:** {floor}\n<!-- /mission -->\n" if floor else ""
    report = "## Report\n\nWrite `docs/reports/YYYY-MM-DD.md`.\n" if loop in ("ok", "earlier") else ""
    open(f"{d}/docs/{loop}.md", "w").write(f"# {loop}\n\n{mission}{report}")
    runs += [json.dumps({"loop": loop, "date": f"{at}:00", "check": c, **({"detail": t} if t else {}),
                         **({"value": v, "better": b} if v is not None else {})}) for at, c, t, v, b in lines]
open(f"{d}/REGISTRY.md", "w").write("\n".join(reg) + "\n")
open(f"{d}/runs.jsonl", "w").write("\n".join(runs) + "\n")
open(f"{d}/docs/reports/2026-11-25.md", "w").write("# 25 Nov\n")
open(f"{d}/docs/reports/2026-11-24.md", "w").write("# 24 Nov\n")
open(f"{d}/achievements.jsonl", "w").write(json.dumps({"loop": "undated", "target": "at least 2", "value": 3, "checkpoint": None, "file": "~/orders.md"}) + "\n" + json.dumps({"date": "2026-11-25", "loop": "target", "project": "Shop", "target": "at least 45 sales a week",
    "value": 48, "checkpoint": "2026-11-25", "file": "https://github.com/demo/shop/blob/main/docs/orders/target.md"}) + "\n")
PY
# the charters on a GitHub repo's default branch, so their links (and the PR a line names) are on github.com
git -C "$D" init -q -b main && git -C "$D" add docs && git -C "$D" -c user.name=t -c user.email=t@t commit -qm docs
git -C "$D" remote add origin https://github.com/demo/shop.git && git -C "$D" update-ref refs/remotes/origin/main HEAD && git -C "$D" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main

python3 fleet/fleet.py >/dev/null
win() { jq -c --arg l "$1" '.rows[] | select(.loop == $l) | [.win_at, .win] + (if .win_link then [.win_link] else [] end)' "$D/fleet/loops.json"; }
is() { [ "$(win "$1")" = "$2" ] || { echo "      $1: $(win "$1")"; false; }; }
none='[null,null]'
weight() { jq -r --arg l "$1" '.rows[] | select(.loop == $l) | .win_weight' "$D/fleet/loops.json"; }
expect "a win's weight: 2 a met Target, 1 a Good that moved; work done has no win" '[ "$(weight target) $(weight gain) $(weight plain)" = "2 1 null" ]'
expect "a failed run is no achievement" "is failed '$none'"
expect "a run that did nothing, or 0 things, is none" "is idle '$none' && is zero '$none'"
expect "a loop with no check lines has none" "is silent '$none'"
expect "work done is never an achievement: a passing check's own line, a report, a merged PR, a repeated line" "is plain '$none' && is ok '$none' && is linked '$none' && is repeat '$none'"
expect "nothing older than 30 days counts" "is old '$none'"
expect "a Good that moved stays the achievement after later runs that only did work" "is newer '[\"2026-11-20\",\"Good 8, up from 3\"]'"
expect "a Good that moved the better way is one, with the value it came from" "is gain '[\"2026-11-25\",\"Good 5, up from 3\"]'"
expect "a Good that fell is none" "is fell '$none'"
expect "lower is better: a Good that fell moved the right way" "is lower '[\"2026-11-25\",\"Good 6, down from 10\"]'"
expect "a Good that rose on a failed check is none" "is failgain '$none'"
expect "a Good that crossed its Floor says so" "is floor '[\"2026-11-25\",\"Good 5, past its Floor of 4 (was 3)\"]'"
expect "a Good that moved carries no line of what the run did" "is sameday '[\"2026-11-25\",\"Good 7, up from 5\"]' && is routine '[\"2026-11-25\",\"Good 5, up from 3\"]' && is stale '[\"2026-11-25\",\"Good 5, up from 3\"]'"
expect "on one day a met Target beats a Good that moved, linked to its Orders" "is target '[\"2026-11-25\",\"Met its Target of at least 45 (Good 48)\",\"https://github.com/demo/shop/blob/main/docs/orders/target.md\"]'"
expect "a Good that moved links the loop's report of that day" "is earlier '[\"2026-11-24\",\"Good 2, up from 1\",\"https://github.com/demo/shop/blob/main/docs/reports/2026-11-24.md\"]'"
expect "a met Target with no date, or a link that isn't a web page, is left out" "is undated '$none'"
exit $fail
