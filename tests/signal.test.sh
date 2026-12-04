#!/usr/bin/env bash
# Checks fleet/signal_read.py: a Good that moved its better way is signal with its cost a unit, a flat or worse one is noise
# at a measured cost at or over the threshold and quiet under it or unmeasured, no pair of readings 6 days apart (or no
# reading this week) is unjudged, a run of noise days carries noise_since across an unjudged day and comes due at
# noise_days, and --record writes one line a day. Made-up registry and ledger only.
# Usage: tests/signal.test.sh   Needs bash, jq and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-12-04T10:00:00
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo '{"signal_rules": {"noise_usd": 5, "noise_days": 14}}' > "$D/fleet.json"
export FLEET_CONFIG=$D/fleet.json
python3 - "$D" <<'PY'
import json, sys
d = sys.argv[1]
# loop: (cost lines [(date, $)], check lines [(date, value, better, total or None)])
loops = {
    "rising":  ([("12-03", 6)], [("11-26", 40, "higher", None), ("12-03", 50, "higher", None)]),
    "falling": ([("12-03", 2)], [("11-26", 9, "lower", None), ("12-03", 4, "lower", None)]),
    "flat":    ([("12-02", 3), ("12-03", 3), ("11-20", 50)], [("11-26", 7, "higher", None), ("12-03", 7, "higher", None)]),
    "cheap":   ([("12-03", 1)], [("11-26", 7, "higher", None), ("12-03", 6, "higher", None)]),
    "cloud":   ([], [("11-26", 100, "higher", None), ("12-03", 100, "higher", None)]),
    "grower":  ([("12-03", 10)], [("12-03", 4, "higher", 54)]),
    "stuck":   ([("12-03", 10)], [("12-03", 0, "higher", 54)]),
    "young":   ([("12-03", 10)], [("12-01", 5, "higher", None), ("12-03", 5, "higher", None)]),
    "stale":   ([("12-03", 10)], [("11-20", 5, "higher", None), ("11-26", 5, "higher", None)]),
    "silent":  ([("12-03", 10)], []),
    "ancient": ([("12-03", 10)], [("09-01", 1, "higher", None), ("12-03", 5, "higher", None)]),
    "lapsed":  ([("12-03", 10)], [("11-26", 7, "higher", None), ("12-03", 7, "higher", None)]),
}
reg = ["## Registry", "", "| Loop | Project | Runtime | Job | Schedule | Parent |", "|---|---|---|---|---|---|"]
runs = []
for loop, (costs, vals) in loops.items():
    reg.append(f"| {loop} | Shop | mac | com.shop.{loop} | daily | boss |")
    runs += [json.dumps({"loop": loop, "date": f"2026-{at}T09:00:00", "cost": c}) for at, c in costs]
    runs += [json.dumps({"loop": loop, "date": f"2026-{at}T09:00:01", "check": "pass", "value": v, "better": b, **({"total": t} if t is not None else {})}) for at, v, b, t in vals]
open(f"{d}/REGISTRY.md", "w").write("\n".join(reg) + "\n")
open(f"{d}/runs.jsonl", "w").write("\n".join(runs) + "\n")
# flat: noise every day from 20 Nov but unjudged on 28 Nov, so 13 recorded noise days and today's is the 14th; stuck was
# noise until 2 Dec, then signal on 3 Dec; lapsed was noise on 1 Oct, then unjudged, so its run carries but counts 2 days
day = lambda date, entries: json.dumps({"date": date, "loops": [{"loop": l, "label": lb, "noise_since": s} for l, lb, s in entries]})
days = [day("2026-10-01", [("lapsed", "noise", "2026-10-01")])]
for n in range(20, 34):
    date = f"2026-11-{n}" if n <= 30 else f"2026-12-0{n - 30}"
    days.append(day(date, [("flat", "unjudged" if n == 28 else "noise", "2026-11-20"), ("stuck", "signal" if n == 33 else "noise", None if n == 33 else "2026-11-20")]))
open(f"{d}/signal.jsonl", "w").write("\n".join(days) + "\n")
PY

python3 fleet/signal_read.py --json > "$D/r.json"
get() { jq -c --arg l "$1" '.loops[] | select(.loop == $l) | [.label, .cost, .move, .dir, .unit_cost, .noise_since]' "$D/r.json"; }
days() { jq -c --arg l "$1" '.loops[] | select(.loop == $l) | .noise_days' "$D/r.json"; }
expect "a level that rose is signal, its cost a unit"           "[ \"\$(get rising)\" = '[\"signal\",6,10,\"up\",0.6,null]' ]"
expect "a lower-is-better level that fell is signal"            "[ \"\$(get falling)\" = '[\"signal\",2,5,\"up\",0.4,null]' ]"
expect "flat at \$5 or more is noise, a cost older than 7 days left out, its run carried over an unjudged day" \
       "[ \"\$(get flat)\" = '[\"noise\",6,0,\"flat\",null,\"2026-11-20\"]' ] && [ \"\$(days flat)\" = 14 ]"
expect "worse under \$5 is quiet"                               "[ \"\$(get cheap)\" = '[\"quiet\",1,-1,\"down\",null,null]' ]"
expect "a loop that never logs a cost is unmeasured, never noise" "[ \"\$(get cloud)\" = '[\"quiet\",null,0,\"flat\",null,null]' ]"
expect "a running total's value is its 7-day gain"              "[ \"\$(get grower)\" = '[\"signal\",10,4,\"up\",2.5,null]' ]"
expect "a total that gained nothing is noise, a new run after a signal day" "[ \"\$(get stuck)\" = '[\"noise\",10,0,\"flat\",null,\"2026-12-04\"]' ]"
expect "readings under 6 days apart are unjudged"               "[ \"\$(get young)\" = '[\"unjudged\",10,null,null,null,null]' ]"
expect "no reading in the last 7 days is unjudged"              "[ \"\$(get stale)\" = '[\"unjudged\",10,null,null,null,null]' ]"
expect "no Good at all is unjudged"                             "[ \"\$(get silent)\" = '[\"unjudged\",10,null,null,null,null]' ]"
expect "a baseline over 14 days old is no baseline"             "[ \"\$(get ancient)\" = '[\"unjudged\",10,null,null,null,null]' ]"
expect "a long-lapsed run carries but counts only recorded noise days" "[ \"\$(get lapsed)\" = '[\"noise\",10,0,\"flat\",null,\"2026-10-01\"]' ] && [ \"\$(days lapsed)\" = 2 ]"
expect "noise for 14 days or more is due, a new run isn't"      "[ \"\$(jq -c .due $D/r.json)\" = '[\"flat\"]' ]"
expect "the parent rides along"                                 "[ \"\$(jq -r '.loops[0].parent' $D/r.json)\" = boss ]"

python3 fleet/signal_read.py --json --record > /dev/null
python3 fleet/signal_read.py --json --record > "$D/r2.json"
expect "--record writes one line a day"                         "[ \"\$(grep -c '\"date\": \"2026-12-04\"' $D/signal.jsonl)\" = 1 ] && [ \"\$(jq .recorded $D/r2.json)\" = false ]"
expect "the plain listing names what's due"                     "python3 fleet/signal_read.py | grep -q '^due: flat '"
exit $fail
