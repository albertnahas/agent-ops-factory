#!/usr/bin/env bash
# Checks each loop's impact (fleet.py's impact): what a run changed outside the fleet, in the run's own words, as its check
# vouched for it. Only a passing check counts; users and money beat shipped, newer beats older; internal and none are never
# delivered; nothing older than 7 days is the week's best; a run that said nothing is unknown. Also what it missed and how long
# since it delivered, and a check (a cloud routine's, which the builder runs) saying it itself. Made-up registry, charters and ledger only.
# Usage: tests/impact.test.sh   Needs bash, jq, git and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-11-26T10:00:00
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" "$D/docs/reports" "$D/checks" && export PATH="$D/bin:$PATH"
printf '#!/bin/sh\nexit 0\n' > "$D/bin/crontab" && chmod +x "$D/bin/crontab"
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo "{\"launch_agents\": \"$D/none\", \"tasks\": \"$D/none\"}" > "$D/fleet.json"
python3 - "$D" <<'PY'
import json, sys
d = sys.argv[1]
# loop: [(date, check, tier, words)]
loops = {
    "helped":  [("2026-11-24T09:00", "pass", "shipped", "gift door trial live at 50%"), ("2026-11-25T09:00", "pass", "users", "answered 6 customer emails, sorted 2 refunds")],
    "newest":  [("2026-11-23T09:00", "pass", "shipped", "fixed the checkout typo"), ("2026-11-25T09:00", "pass", "shipped", "merged 3 PRs: new pricing page live")],
    "failed":  [("2026-11-25T09:00", "fail", "users", "sent 40 emails")],
    "busy":    [("2026-11-25T09:00", "pass", "internal", "wrote the weekly memo")],
    "missed":  [("2026-11-10T09:00", "pass", "money", "3 premium sales"), ("2026-11-25T09:00", "pass", "none", "no post went out: the image API was down")],
    "dry":     [("2026-11-12T09:00", "pass", "shipped", "guide live")],
    "quiet":   [("2026-11-25T09:00", "pass", None, None)],
    "linked":  [("2026-11-24T09:00", "pass", "users", "replied to 4 reviews")],
}
reg = ["## Registry", "", "| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by |", "|---|---|---|---|---|---|---|---|"]
runs = []
for loop, lines in loops.items():
    report = "## Report\n\nWrite `docs/reports/YYYY-MM-DD.md`.\n" if loop == "linked" else ""
    reg.append(f"| {loop} | Shop | cloud | routine:{loop} | daily | `docs/{loop}.md` | | you |")
    open(f"{d}/docs/{loop}.md", "w").write(f"# {loop}\n\n{report}")
    runs += [json.dumps({"loop": loop, "date": f"{at}:00", "check": c, **({"impact_tier": t, "impact": w} if t else {})}) for at, c, t, w in lines]
# a cloud routine logs nothing: the builder runs its check, which says its impact itself
reg.append("| routine | Shop | cloud | routine:routine | daily | `docs/routine.md` | `checks/routine.py` | you |")
open(f"{d}/docs/routine.md", "w").write("# routine\n")
open(f"{d}/checks/routine.py", "w").write('print("published 2 posts")\nprint("impact: users - 2 posts went out to 1,200 followers")\n')
reg.append("| broke | Shop | cloud | routine:broke | daily | `docs/broke.md` | `checks/broke.py` | you |")
open(f"{d}/docs/broke.md", "w").write("# broke\n")
open(f"{d}/checks/broke.py", "w").write('print("impact: none - the feed was down")\nraise SystemExit(1)\n')
import os; os.makedirs(f"{d}/fleet", exist_ok=True)
open(f"{d}/fleet/cloud.json", "w").write(json.dumps({"at": "2026-11-26T09:00:00", "routines": [{"name": "routine", "enabled": True, "cron": "0 6 * * *",
    "next_run_at": "2026-11-27T06:00:00", "last_status": "succeeded", "last_finished_at": "2026-11-26T06:10:00"},
    {"name": "broke", "enabled": True, "cron": "0 6 * * *", "next_run_at": "2026-11-27T06:00:00", "last_status": "succeeded", "last_finished_at": "2026-11-26T06:10:00"}]}))
open(f"{d}/REGISTRY.md", "w").write("\n".join(reg) + "\n")
open(f"{d}/runs.jsonl", "w").write("\n".join(runs) + "\n")
open(f"{d}/docs/reports/2026-11-24.md", "w").write("# 24 Nov\n")
PY
git -C "$D" init -q -b main && git -C "$D" add docs && git -C "$D" -c user.name=t -c user.email=t@t commit -qm docs
git -C "$D" remote add origin https://github.com/demo/shop.git && git -C "$D" update-ref refs/remotes/origin/main HEAD && git -C "$D" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main

python3 fleet/fleet.py >/dev/null && python3 fleet/fleet.py >/dev/null  # built twice: a run's impact is kept once
row() { jq -c --arg l "$1" ".rows[] | select(.loop == \$l) | $2" "$D/fleet/loops.json"; }
is() { [ "$(row "$1" "$2")" = "$3" ] || { echo "      $1: $(row "$1" "$2")"; false; }; }
best='[.impact_at, .impact_tier, .impact]'
expect "people beat a change that went live, in the run's own words" "is helped '$best' '[\"2026-11-25\",\"users\",\"answered 6 customer emails, sorted 2 refunds\"]'"
expect "on the same tier, the newer wins" "is newest '$best' '[\"2026-11-25\",\"shipped\",\"merged 3 PRs: new pricing page live\"]'"
expect "a failed check vouches for nothing" "is failed '$best' '[null,null,null]' && is failed '.impact_since' 'null'"
expect "work only for the fleet is never delivered" "is busy '$best' '[null,null,null]' && is busy '.impact_known' 'true'"
expect "with nothing this week it says what its run missed, since it last delivered" "is missed '[.impact, .impact_since, .missed_at, .missed]' '[null,\"2026-11-10\",\"2026-11-25\",\"no post went out: the image API was down\"]'"
expect "nothing older than 7 days is the week's best, but it dates the last delivery" "is dry '[.impact, .impact_since, .missed]' '[null,\"2026-11-12\",null]'"
expect "a run that said nothing is unknown, not none" "is quiet '[.impact_known, .impact, .missed]' '[null,null,null]'"
expect "the impact links the loop's report of that day" "is linked '.impact_link' '\"https://github.com/demo/shop/blob/main/docs/reports/2026-11-24.md\"'"
expect "a cloud routine's check, which the builder runs, says its impact itself" "is routine '$best' '[\"2026-11-26\",\"users\",\"2 posts went out to 1,200 followers\"]'"
cases() { python3 - <<'PY'
import sys; sys.path.insert(0, "fleet"); from fleet import check_impact as c
for out in ["published\nimpact: shipped - x\n**no**\nImpact: Users \u2014 2 posts out to 1,200 followers", "impact: none", "- **Impact:** money - 3 sales",
            "impact: users-facing page", "impact: shipped\nnext line", "Impact: users - real\n```\nImpact: money - example\n```", "done"]: print(c(out))
PY
}
expect "a cloud routine's impact is kept once per run, so it lasts past the day; a failing check keeps none" "[ \$(grep -c '\"loop\": \"routine\".*impact_tier' $D/goods.jsonl) = 1 ] && ! grep -q '\"loop\": \"broke\".*impact' $D/goods.jsonl && is broke '.impact_known' 'null'"
expect "a check's own line is read as agent-ops-kit's impact.jq reads it: the last one outside a code fence, shapes around it, the tier alone, a bare none" '[ "$(cases)" = "{'"'"'impact_tier'"'"': '"'"'users'"'"', '"'"'impact'"'"': '"'"'2 posts out to 1,200 followers'"'"'}
{'"'"'impact_tier'"'"': '"'"'none'"'"', '"'"'impact'"'"': '"'"'nothing changed outside the fleet'"'"'}
{'"'"'impact_tier'"'"': '"'"'money'"'"', '"'"'impact'"'"': '"'"'3 sales'"'"'}
{}
{}
{'"'"'impact_tier'"'"': '"'"'users'"'"', '"'"'impact'"'"': '"'"'real'"'"'}
{}" ] || { cases | sed "s/^/      /"; false; }'
exit $fail
