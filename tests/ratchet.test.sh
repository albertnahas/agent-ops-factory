#!/usr/bin/env bash
# Checks the bar and the ratchet: a parseable Floor sets the KPI's bar over the check's own, a Floor that doesn't parse falls
# back to it, a Target reads met, below or none, and fleet/ratchet.py names a Target met at its Next check (the supervisor
# decides the raise) and proposes a Floor raise after 4 weeks safe of it, for the loop's parent (the chief's when it has none),
# and nothing with fewer weeks, a week missing or a share against a Good that isn't one. With --record each met Target lands
# once in the achievements ledger and stays there after the Target is raised, and the dashboard's rows carry it; the level
# ledger notes each Floor and Target the first time, then a row for each change with its commit. Made-up charters, Orders and
# ledger only.
# Usage: tests/ratchet.test.sh   Needs bash, jq and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-11-26T10:00:00  # a Thursday in ISO week 48
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" "$D/fleet" "$D/docs/orders" && export PATH="$D/bin:$PATH"
printf '#!/bin/sh\nexit 0\n' > "$D/bin/crontab" && chmod +x "$D/bin/crontab"
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo "{\"launch_agents\": \"$D/none\", \"tasks\": \"$D/none\"}" > "$D/fleet.json"
python3 - "$D" <<'PY'
import json, sys
d = sys.argv[1]
# loop: (Floor, Target or None, [(date, value, check's better, check's bar)])
week = {45: "2026-11-05", 46: "2026-11-12", 47: "2026-11-19", 48: "2026-11-25"}
loops = {
    "lift":   ("at least 3,500 visits a week", "at least 4,000 visits", [(week[48], 3000, "higher", 10)]),
    "loose":  ("keep it healthy", None, [(week[48], 70, "higher", 62)]),
    "lower":  ("a median of at most 5 minutes", "at most 3 minutes", [(week[48], 4, "higher", 1)]),
    "hit":    ("at least 10", "at least 12", [(week[48], 15, "higher", None)]),
    "steady": ("at least 28 orders a week", "at least 45 orders a week",
               [(week[45], 40, "higher", None), (week[46], 46, "higher", None), (week[47], 50, "higher", None),
                ("2026-11-23", 39, "higher", None), (week[48], 48, "higher", None)]),
    "short":  ("at least 28", "at least 45", [(week[47], 50, "higher", None), (week[48], 52, "higher", None)]),
    "gap":    ("at least 28", "at least 45", [(week[45], 50, "higher", None), (week[47], 50, "higher", None), (week[48], 52, "higher", None)]),
    "cap":    ("at least $1,000 a month", "at least $1,200 a month", [(week[w], v, "higher", None) for w, v in ((45, 2000), (46, 2100), (47, 2200), (48, 2300))]),
    "rate":   ("at least 0.5", None, [(week[w], v, "higher", None) for w, v in ((45, 0.731), (46, 0.8), (47, 0.9), (48, 0.85))]),
    "exact":  ("at least 0.5", None, [(week[w], v, "higher", None) for w, v in ((45, 0.57), (46, 0.8), (47, 0.9), (48, 0.85))]),
    "later":  ("unmeasured: from December, at least 1 bet a month", None, [(week[48], 3, "higher", 4)]),
    "fast":   ("at most 10 minutes", None, [(week[45], 5, "lower", None), (week[46], 6, "lower", None), (week[47], 4, "lower", None),
               ("2026-11-23", 7, "lower", None), (week[48], 3, "lower", None)]),
    "share":  ("at least 40% of visits", None, [(week[w], v, "higher", None) for w, v in ((45, 50), (46, 55), (47, 60), (48, 52))]),
    "pct":    ("at least 40% of visits", None, [(week[w], v, "higher", None) for w, v in ((45, 50), (46, 55), (47, 60), (48, 52))]),
}
parent = {"steady": "boss"}  # rate is the chief; the rest have Parent you, so the chief decides their Floors
reg = ["## Registry", "", "| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Parent | Role | Improver |", "|---|---|---|---|---|---|---|---|---|---|",
       "| boss | Shop | cloud | routine:boss | daily | | | rate | manager | |"]
runs = []
for loop, (floor, target, vals) in loops.items():
    reg.append(f"| {loop} | Shop | cloud | routine:{loop} | daily | `docs/{loop}.md` | | {parent.get(loop, 'you')} | {'chief' if loop == 'rate' else ''} | {'on' if loop == 'lift' else ''} |")
    open(f"{d}/docs/{loop}.md", "w").write(f"# {loop}\n\nOrders: [orders/{loop}.md](./orders/{loop}.md)\n\n## Mission\n\n<!-- mission -->\n- **Floor:** {floor}\n<!-- /mission -->\n")
    nxt = "2026-11-26" if loop in ("steady", "lower") else "2026-12-31"  # due today for steady (met) and lower (below)
    if target: open(f"{d}/docs/orders/{loop}.md", "w").write(f"# Orders\n\n- **Target:** {target}\n\nNext check: {nxt}\n")
    runs += [json.dumps({"loop": loop, "date": f"{at}T09:00:00", "check": "pass", "value": v, "better": b, **({"bar": bar} if bar is not None else {}), **({"unit": "%"} if loop == "pct" else {})}) for at, v, b, bar in vals]
open(f"{d}/REGISTRY.md", "w").write("\n".join(reg) + "\n")
open(f"{d}/runs.jsonl", "w").write("\n".join(runs) + "\n")
PY

python3 fleet/fleet.py >/dev/null
row() { jq -c --arg l "$1" '.rows[] | select(.loop == $l) | [.kpi, .kpi_value, .kpi_bar, .kpi_better, .target_value, .target_state]' "$D/fleet/loops.json"; }
expect "a Floor that parses sets the bar over the check's own, commas and all" "[ \"\$(row lift)\" = '[\"below\",3000,3500,\"higher\",4000,\"below\"]' ]"
expect "an at most Floor, after other words, means lower is better" "[ \"\$(row lower)\" = '[\"met\",4,5,\"lower\",3,\"below\"]' ]"
expect "a Floor that doesn't parse falls back to the check's bar, and no Target is none" "[ \"\$(row loose)\" = '[\"met\",70,62,\"higher\",null,\"none\"]' ]"
expect "an unmeasured: Floor is no level, so the check's bar counts" "[ \"\$(row later)\" = '[\"below\",3,4,\"higher\",null,\"none\"]' ]"
expect "a Good at or past its Target is met"  "[ \"\$(row hit)\" = '[\"met\",15,10,\"higher\",12,\"met\"]' ]"
python3 fleet/improve_read.py >/dev/null
expect "the improver reads the same bar, by the same function" "jq -e 'select(.loop == \"lift\") | [.kpi, .bar, .target_value, .target_state] == [\"below\", 3500, 4000, \"below\"]' $D/kpi.jsonl >/dev/null"

python3 fleet/ratchet.py --json > "$D/r.json"
cand() { jq -c --arg l "$1" --arg k "$2" '.candidates[] | select(.loop == $l and .kind == $k) | del(.file, .project, .text)' "$D/r.json"; }
expect "a Target met at its Next check: named for its supervisor, with no number proposed" \
  "[ \"\$(cand steady target)\" = '{\"loop\":\"steady\",\"kind\":\"target\",\"owner\":\"supervisor\",\"better\":\"higher\",\"current\":45,\"value\":48,\"as_of\":\"2026-11-25\",\"checkpoint\":\"2026-11-26\",\"from\":\"- **Target:** at least 45 orders a week\"}' ]"
expect "a Target met before its Next check, or below at it, is no candidate" "jq -e '[.candidates[] | select(.kind == \"target\") | .loop] == [\"steady\"]' $D/r.json >/dev/null"
expect "a Floor safe 4 weeks running: raise it to the worst reading of them, its parent's call" \
  "[ \"\$(cand steady floor)\" = '{\"loop\":\"steady\",\"kind\":\"floor\",\"owner\":\"parent\",\"parent\":\"boss\",\"better\":\"higher\",\"current\":28,\"proposed\":39,\"weeks\":[{\"week\":\"2026-W45\",\"value\":40},{\"week\":\"2026-W46\",\"value\":46},{\"week\":\"2026-W47\",\"value\":50},{\"week\":\"2026-W48\",\"value\":39}],\"from\":\"- **Floor:** at least 28 orders a week\",\"to\":\"- **Floor:** at least 39 orders a week\"}' ]"
expect "the change keeps the file it goes in" "jq -e '[.candidates[] | select(.loop == \"steady\") | .file | sub(\".*/docs/\"; \"docs/\")] == [\"docs/orders/steady.md\", \"docs/steady.md\"]' $D/r.json >/dev/null"
expect "a Floor raise past the Target says to raise the Target first, its currency sign and commas kept" \
  "jq -e '[.candidates[] | select(.loop == \"cap\") | [.kind, .proposed, .to, .note]] == [[\"floor\", 2000, \"- **Floor:** at least \$2,000 a month\", \"passes the Target at least \$1,200 a month: raise the Target first\"]]' $D/r.json >/dev/null"
expect "a Floor is rounded toward the loose side, and one at two decimals isn't moved" "jq -e '[.candidates[] | select(.loop == \"rate\" or .loop == \"exact\") | [.loop, .proposed]] == [[\"rate\", 0.73], [\"exact\", 0.57]]' $D/r.json >/dev/null"
expect "an at most Floor takes each week's highest reading, and proposes the highest of those" "jq -e '[.candidates[] | select(.loop == \"fast\") | [.proposed, [.weeks[].value]]] == [[7, [5, 6, 4, 7]]]' $D/r.json >/dev/null"
expect "a loop with Parent you goes to the chief, and so does the chief's own" "jq -e '[.candidates[] | select(.kind == \"floor\" and (.loop == \"cap\" or .loop == \"rate\")) | .parent] == [\"rate\", \"rate\"]' $D/r.json >/dev/null"
expect "a share Floor needs a share Good: % on the Good's rows proposes, none doesn't" "jq -e '[.candidates[] | select(.loop == \"share\" or .loop == \"pct\") | [.loop, .proposed, .to]] == [[\"pct\", 50, \"- **Floor:** at least 50% of visits\"]]' $D/r.json >/dev/null"
expect "fewer weeks, or a week missing, proposes nothing" "jq -e '[.candidates[] | select(.loop == \"short\" or .loop == \"gap\")] == []' $D/r.json >/dev/null"
expect "a loop below its Floor or Target, or met with no Target, proposes nothing" "jq -e '[.candidates[] | select(.loop == \"lift\" or .loop == \"lower\" or .loop == \"loose\" or .loop == \"hit\")] == []' $D/r.json >/dev/null"
expect "with no value this week yet, the weeks end last week" "FLEET_NOW=2026-11-30T10:00:00 python3 fleet/ratchet.py --json | jq -e '[.candidates[] | select(.loop == \"steady\" and .kind == \"floor\")] | length == 1' >/dev/null"
expect "the plain output prints one line a candidate" "python3 fleet/ratchet.py | grep -qF 'Floor raise steady (parent boss): 28 -> 39 from weeks 40, 46, 50, 39 in '"

python3 fleet/ratchet.py --json --record > "$D/r.json"
expect "--record adds each met Target to the ledger, never a Floor" "jq -e '[.recorded[] | [.loop, .target, .value, .checkpoint]] == [[\"steady\", \"at least 45 orders a week\", 48, \"2026-11-26\"]]' $D/r.json >/dev/null && [ \$(wc -l < $D/achievements.jsonl) -eq 1 ]"
expect "a second run records nothing new" "python3 fleet/ratchet.py --json --record | jq -e '.recorded == []' >/dev/null && [ \$(wc -l < $D/achievements.jsonl) -eq 1 ]"
expect "the first --record notes each Floor and Target with no subject, so nothing is announced" \
  "jq -e '.changed == []' $D/r.json >/dev/null && jq -se 'length == 21 and all(has(\"subject\") | not) and any(. == {date: \"2026-11-26\", loop: \"steady\", kind: \"target\", new: \"at least 45 orders a week\"})' $D/levels.jsonl >/dev/null"
# the charters on a GitHub repo's default branch, so a change links its commit
git -C "$D" init -q && git -C "$D" add -A && git -C "$D" -c user.name=t -c user.email=t@t commit -qm seed
git -C "$D" remote add origin https://github.com/demo/shop.git && git -C "$D" update-ref refs/remotes/origin/main HEAD && git -C "$D" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
sed -i.bak 's/at least 45 orders a week/at least 48 orders a week/' "$D/docs/orders/steady.md"
git -C "$D" -c user.name=t -c user.email=t@t commit -qam "steady: Target to 48 after meeting 45" && git -C "$D" update-ref refs/remotes/origin/main HEAD
python3 fleet/fleet.py >/dev/null
expect "the met goal outlives the raised Target, on the loop's dashboard row" \
  "jq -e '.rows[] | select(.loop == \"steady\") | [.target, .achievements] == [\"at least 48 orders a week\", \"2026-11-26 | at least 45 orders a week | 48\"]' $D/fleet/loops.json >/dev/null"
expect "a loop that met nothing has no achievements" "jq -e '.rows[] | select(.loop == \"lift\") | .achievements == null' $D/fleet/loops.json >/dev/null"
python3 fleet/ratchet.py --json --record > "$D/r.json"
expect "a changed Target is one row, from its parent to you, with the commit's subject as the reason and its link" \
  "jq -e --arg sha \$(git -C $D rev-parse HEAD) '.changed == [{date: \"2026-11-26\", loop: \"steady\", about: \"steady\", from: \"boss\", to: \"you\", kind: \"target\", old: \"at least 45 orders a week\", new: \"at least 48 orders a week\", subject: \"Target at least 45 -> at least 48: steady: Target to 48 after meeting 45\", link: (\"https://github.com/demo/shop/commit/\" + \$sha)}]' $D/r.json >/dev/null"
expect "a change is announced once" "python3 fleet/ratchet.py --json --record | jq -e '.changed == []' >/dev/null"

[ "$fail" -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
