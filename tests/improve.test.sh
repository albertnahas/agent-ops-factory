#!/usr/bin/env bash
# Checks the improver's reading and its outcome check: the registry's Improver column, each loop's KPI line, and each
# change read as kept, reverted or closed, or left for later, from a made-up registry, ledger and history. A gh stand-in
# answers for the PRs, so nothing real is read.
# Usage: tests/improve.test.sh   Needs bash, jq and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-11-22T10:00:00
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" "$D/fleet" && export PATH="$D/bin:$PATH"
printf '#!/bin/sh\nexit 0\n' > "$D/bin/crontab"
cat > "$D/bin/gh" <<'EOF'
#!/bin/sh
case $3 in
  */pull/1|*/pull/2|*/pull/3|*/pull/4) echo '{"state":"MERGED","mergedAt":"2026-11-10T12:00:00Z"}';;
  */pull/5) echo '{"state":"CLOSED","mergedAt":null}';;
  */pull/6) echo '{"state":"MERGED","mergedAt":"2026-11-20T12:00:00Z"}';;
  */pull/7) echo '{"state":"OPEN","mergedAt":null}';;
  */pull/8) echo '{"state":"MERGED","mergedAt":"2026-11-15T12:00:00Z"}';;
  *) echo "no such PR: $3" >&2; exit 1;;
esac
EOF
chmod +x "$D/bin/"*
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo "{\"launch_agents\": \"$D/none\", \"tasks\": \"$D/none\"}" > "$D/fleet.json"
cat > "$D/REGISTRY.md" <<'EOF'
## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Improver |
|---|---|---|---|---|---|---|---|---|
| up | Shop | cloud | routine:up | daily | | | you | on |
| down | Shop | cloud | routine:down | daily | | | you | on |
| even | Shop | cloud | routine:even | daily | | | you | On |
| bare | Shop | cloud | routine:bare | daily | | | you | on |
| nobar | Shop | cloud | routine:nobar | daily | | | you | on |
| off | Shop | cloud | routine:off | daily | | | you | |
EOF
# a check line a day from 1 to 21 Nov: up rises past its bar on the 10th; down drops below it on the 15th. From the 10th:
# fixed stops failing with 'lacks: Published'; stuck keeps failing with it; swapped trades it, on even days, for a timeout every
# day; worse stops failing but its Good drops from 10 to 4; slower's and steady's, lower is better, go from 20 or 35 to 40
# and to 30; tally's total gains 3 a run instead of 1 as it stops failing with
# 'no post'; gappy gains 1 a run throughout but from the 10th logs its total only every other day
python3 - "$D/runs.jsonl" <<'EOF'
import json, sys
def line(loop, day, check="pass", **good): return json.dumps({"loop": loop, "date": f"2026-11-{day:02d}T12:00:00Z", "check": check, **good})
lacks = lambda loop, d, fails, **good: line(loop, d, "fail", detail="Day 3; lacks: Published", **good) if fails else line(loop, d, **good)
out = []
for d in range(1, 22):
    out += [line("up", d, value=0.7 if d < 10 else 0.9, better="higher", bar=0.8), line("down", d, value=80 if d < 15 else 50, better="higher", bar=62),
            line("even", d, value=5, better="higher", bar=5), line("bare", d), line("nobar", d, value=3, better="higher"), line("off", d, value=1, better="higher", bar=2),
            lacks("fixed", d, d < 10, value=5, better="higher"), lacks("stuck", d, True, value=5, better="higher"),
            lacks("swapped", d, d % 2 == 0) if d < 10 else line("swapped", d, "fail", detail="timeout"),
            lacks("worse", d, d < 10 and d % 2 == 0, value=10 if d < 10 else 4, better="higher"), lacks("slower", d, d < 10, value=(20, 35)[d % 2] if d < 10 else 40, better="lower"),
            lacks("steady", d, d < 10, value=(20, 35)[d % 2] if d < 10 else 30, better="lower"),
            line("tally", d, "fail" if d < 10 and d % 3 == 0 else "pass", detail="no post", value=100, better="higher", total=d if d < 10 else 3 * d - 18),
            line("gappy", d, value=7, better="higher", **({"total": d} if d < 10 or d % 2 else {}))]
out += [line("late", d, value=1, better="higher") for d in range(13, 22)] + [line("young", 21, value=9, better="higher"), "not json"]
open(sys.argv[1], "w").write("\n".join(out) + "\n")
EOF
# each run's 1% line, as claude-run logs it: up names one a day from the 12th (its last 7 are 15 to 21 Nov), a later one
# isn't seen yet, off names one but hasn't Improver on, and a blank one is no friction
for d in $(seq 12 21); do echo "{\"loop\":\"up\",\"date\":\"2026-11-${d}T12:30:00\",\"subtype\":\"success\",\"friction\":\"the fetch timed out on day $d\"}"; done >> "$D/runs.jsonl"
printf '%s\n' '{"loop":"up","date":"2026-11-23T12:30:00","subtype":"success","friction":"not yet"}' '{"loop":"off","date":"2026-11-21T12:30:00","subtype":"success","friction":"off says"}' \
  '{"loop":"even","date":"2026-11-21T12:30:00","subtype":"success","friction":" "}' >> "$D/runs.jsonl"
c() { echo "{\"id\":\"$1\",\"date\":\"$2\",\"loop\":\"$3\",\"pr\":\"https://github.com/o/r/pull/$4\",\"change\":\"Change $1\",\"metric\":\"good\",\"better\":\"higher\"$5}"; }
{
  c k1 2026-11-09 fixed 1 ',"targets":"LACKS: published","runs":1'
  c s1 2026-11-09 stuck 2 ',"targets":"lacks: Published","runs":2'
  c w1 2026-11-09 swapped 3 ',"targets":"lacks: Published","runs":3'
  c g1 2026-11-09 worse 4 ',"targets":"lacks: Published","runs":1'
  c b1 2026-11-09 slower 4 ',"targets":"lacks: Published","runs":1' | sed 's/"higher"/"lower"/'
  c b2 2026-11-09 steady 4 ',"targets":"lacks: Published","runs":1' | sed 's/"higher"/"lower"/'
  c t1 2026-11-09 tally 1 ',"targets":"no post","runs":2'
  c p1 2026-11-09 gappy 2 ',"targets":"no post","runs":3'
  c r1 2026-11-15 down 8 ',"targets":"timeout","runs":3'
  c l1 2026-11-12 late 8 ',"targets":"timeout","runs":3'
  c x1 2026-11-09 shut 5 ',"targets":"timeout","runs":1'
  c d2 2026-11-20 down 9 ''
  c n1 2026-11-19 young 6 ',"targets":"timeout","runs":2,"read_date":"2026-11-23"'
  c o1 2026-11-21 wait 7 ',"targets":"timeout","runs":1'
  c m1 2026-11-21 fixed 1 ',"runs":1'
  c z0 2026-11-21 fixed 1 ',"targets":"timeout","runs":0'
  c z4 2026-11-21 fixed 1 ',"targets":"timeout","runs":4'
  c z3 2026-11-21 fixed 1 ',"targets":"timeout","runs":"3"'
  c u1 2026-11-21 other 66 ',"targets":"timeout","runs":1'
  echo 'not json'
} > "$D/improvements.jsonl"

# The registry column
python3 fleet/fleet.py >/dev/null
expect "Improver on (any case) rides on the loop's row, blank is off" "jq -e '[.rows[] | select(.loop == \"up\" or .loop == \"even\" or .loop == \"off\") | [.loop, .improver]] | sort == [[\"even\", true], [\"off\", false], [\"up\", true]]' $D/fleet/loops.json >/dev/null"
expect "--check passes Improver on and blank" "python3 fleet/fleet.py --check >/dev/null"
sed 's/| you | |$/| you | maybe |/' "$D/REGISTRY.md" > "$D/bad.md" && echo "{\"registry\": \"$D/bad.md\"}" > "$D/bad.json"
expect "--check rejects any other Improver value" "! FLEET_CONFIG=$D/bad.json python3 fleet/fleet.py --check > $D/said && grep -q 'Registry row off: Improver is on or blank' $D/said"

# The reading
jq '(.rows[] | select(.loop == "down") | .status) = "silent" | (.rows[] | select(.loop == "even") | .status) = "paused"' "$D/fleet/loops.json" > "$D/l.json" && mv "$D/l.json" "$D/fleet/loops.json"
python3 fleet/improve_read.py --json > "$D/read.json"
expect "not_running lists each loop with Improver on that the fleet shows silent or paused" "jq -e '.not_running == [\"down\", \"even\"]' $D/read.json >/dev/null"
K=$D/kpi.jsonl
kpi() { jq -c --arg l "$1" 'select(.loop == $l) | del(.date)' "$K"; }
expect "met: the latest value at or past its bar, as of its date"        "[ \"\$(kpi up)\" = '{\"loop\":\"up\",\"as_of\":\"2026-11-21\",\"value\":0.9,\"better\":\"higher\",\"target_state\":\"none\",\"bar\":0.8,\"kpi\":\"met\"}' ] && [ \"\$(kpi even)\" = '{\"loop\":\"even\",\"as_of\":\"2026-11-21\",\"value\":5,\"better\":\"higher\",\"target_state\":\"none\",\"bar\":5,\"kpi\":\"met\"}' ]"
expect "below: since the streak began, attempts since then, escalated at 2 of 2" "[ \"\$(kpi down)\" = '{\"loop\":\"down\",\"as_of\":\"2026-11-21\",\"value\":50,\"better\":\"higher\",\"target_state\":\"none\",\"bar\":62,\"kpi\":\"below\",\"since\":\"2026-11-15\",\"attempts\":2,\"of\":2,\"escalated\":true}' ]"
expect "measured: a value with no bar"                  "[ \"\$(kpi nobar)\" = '{\"loop\":\"nobar\",\"as_of\":\"2026-11-21\",\"value\":3,\"better\":\"higher\",\"target_state\":\"none\",\"kpi\":\"measured\"}' ]"
expect "no KPI: no value"                               "[ \"\$(kpi bare)\" = '{\"loop\":\"bare\",\"kpi\":\"no KPI\",\"target_state\":\"none\"}' ]"
expect "a loop without Improver on gets no KPI line"     "[ -z \"\$(kpi off)\" ] && [ \$(wc -l < $K) -eq 5 ] && jq -e 'select(.date == \"2026-11-22\")' $K >/dev/null"
jq -Rsc '[split("\n")[] | fromjson? | select(.outcome)] | map({(.id): .}) | add' "$D/improvements.jsonl" > "$D/out.json"
O() { jq -e "$1" "$D/out.json" >/dev/null; }
q() { printf '"the failure \\u0027%s\\u0027 %s"' "$1" "$2"; }
expect "kept: the failure it targets is gone over 1 run, matched ignoring case, and nothing got worse" "O '.k1 | [.outcome, .moved, .pass_rate_before, .pass_rate_after, .baseline, .after] == [\"kept\", true, 0, 1, 5, 5] and .result == $(q 'LACKS: published' 'is gone over 1 run; checks passed 100% vs 0% before; Good no worse than 5')'"
expect "reverted: the failure it targets is still there" "O '.s1 | .outcome == \"reverted\" and .moved == false and .result == $(q 'lacks: Published' 'came back in 2 of 2 runs; checks passed 0% vs 0% before; Good no worse than 5')'"
expect "reverted: its failure is gone but another one drops the pass rate" "O '.w1 | .outcome == \"reverted\" and .pass_rate_after == 0 and .pass_rate_before > 0.4 and (.result | contains(\"is gone over 3 runs; checks passed 0% vs 43% before\"))'"
expect "reverted: a Good worse than the worst before it, with the pass rate up" "O '(.g1 | .outcome == \"reverted\" and .pass_rate_after == 1 and .baseline == 10 and .after == 4 and (.result | endswith(\"Good fell to 4, worse than 10\"))) and (.r1 | [.outcome, .baseline, .after] == [\"reverted\", 80, 50]) and (.b1 | [.outcome, .baseline, .after] == [\"reverted\", 35, 40])'"
expect "kept: lower is better, and the Good after is no worse than the worst before" "O '.b2 | [.outcome, .baseline, .after] == [\"kept\", 35, 30]'"
expect "kept: a running total is read on its gain each run" "O '.t1 | [.outcome, .baseline, .after] == [\"kept\", 1, 3]'"
expect "a gap in a running total is not read as a gain"   "O '.p1 | [.outcome, .baseline, .after] == [\"kept\", 1, 1]'"
expect "kept with no checks before it: no pass rate or Good before, so both hold and are left out" "O '.l1 | .outcome == \"kept\" and (has(\"pass_rate_before\") or has(\"baseline\") | not) and (.result | endswith(\"vs no checks before\"))'"
expect "closed: the PR closed without merging"           "O '.x1 | [.outcome, .moved] == [\"closed\", false]'"
expect "nothing: fewer than runs checks after, an open PR, a field missing, runs not 1 to 3, or gh failing" "O '[.n1, .o1, .d2, .m1, .z0, .z4, .z3, .u1] == [null, null, null, null, null, null, null, null]'"
expect "outcome lines carry no date and no margin"        "O 'length == 11 and all(.[]; (has(\"date\") or has(\"margin\")) | not)'"
expect "--json: reverts owed, open changes with their loop and target, and the hit rate" "jq -e '.reverts_owed == [\"s1\",\"w1\",\"g1\",\"b1\",\"r1\"] and .open == [{\"id\":\"n1\",\"loop\":\"young\",\"change\":\"Change n1\",\"targets\":\"timeout\",\"read_date\":\"2026-11-23\"},{\"id\":\"o1\",\"loop\":\"wait\",\"change\":\"Change o1\",\"targets\":\"timeout\",\"read_date\":null},{\"id\":\"u1\",\"loop\":\"other\",\"change\":\"Change u1\",\"targets\":\"timeout\",\"read_date\":null}] and .unreadable == [\"d2\",\"m1\",\"z0\",\"z4\",\"z3\"] and .unreachable == [\"u1\"] and .hit_rate == {\"hits\":5,\"read\":10,\"stopped\":false}' $D/read.json >/dev/null"
expect "--json: each loop with Improver on gets its last 7 1% lines, newest first, none from the future or a blank" "jq -e '.frictions | (keys == [\"bare\",\"down\",\"even\",\"nobar\",\"up\"]) and (.up | length == 7 and .[0] == {\"date\":\"2026-11-21T12:30:00\",\"text\":\"the fetch timed out on day 21\"} and .[6].text == \"the fetch timed out on day 15\") and .even == [] and .bare == []' $D/read.json >/dev/null"
expect "a loop's row carries its latest 1% line and when" "jq -e '[.rows[] | select(.loop == \"up\" or .loop == \"bare\") | [.loop, .friction, .friction_at]] | sort == [[\"bare\", null, null], [\"up\", \"the fetch timed out on day 21\", \"2026-11-21T12:30\"]]' $D/fleet/loops.json >/dev/null"
cp "$K" "$D/kpi.before" && cp "$D/improvements.jsonl" "$D/imp.before"
python3 fleet/improve_read.py > "$D/said"
expect "a second run the same day appends nothing"       "cmp -s $K $D/kpi.before && cmp -s $D/improvements.jsonl $D/imp.before"
expect "the summary says what is owed"                   "grep -q 'reverts owed: s1, w1, g1, b1, r1 · hit rate: 5 of 10' $D/said"

# The outcome check
chk() { python3 improver/check.py > "$D/said"; }
expect "check fails while a revert is owed"              "! chk && grep -q 's1 was reverted with no revert_pr' $D/said"
for i in s1 w1 g1 b1 r1; do echo "{\"id\":\"$i\",\"revert_pr\":\"https://github.com/o/r/pull/1$i\"}" >> "$D/improvements.jsonl"; done
expect "its Good counts the kept changes whose Good rose, within 30 days" "chk && [ \"\$(tail -1 $D/said)\" = 'good: 2 higher' ]"
cp "$D/improvements.jsonl" "$D/imp.ok" && grep '"k1"' "$D/imp.ok" > "$D/improvements.jsonl"
expect "a kept change whose Good only held counts none" "chk && [ \"\$(tail -1 $D/said)\" = 'good: 0 higher' ]"
kept() { printf '%s\n' "{\"id\":\"$1\",\"date\":\"$2\",\"loop\":\"up\",\"better\":\"$3\"}" "{\"id\":\"$1\",\"outcome\":\"kept\",\"moved\":true,\"baseline\":$4,\"after\":$5}"; }
kept l1 2026-10-22 higher 5 9 > "$D/improvements.jsonl"
expect "a kept, lifted change opened 31 days ago counts none" "chk && [ \"\$(tail -1 $D/said)\" = 'good: 0 higher' ]"
kept l2 2026-10-23 higher 5 9 > "$D/improvements.jsonl"
expect "a kept, lifted change opened 30 days ago counts" "chk && [ \"\$(tail -1 $D/said)\" = 'good: 1 higher' ]"
kept l3 2026-11-09 lower 35 30 > "$D/improvements.jsonl"
expect "lower is better: a Good after below the one before counts" "chk && [ \"\$(tail -1 $D/said)\" = 'good: 1 higher' ]"
full='"date":"2026-11-22","pr":"https://github.com/o/r/pull/20","change":"Shorter steps","trace":["runs.jsonl:4"],"hypothesis":"h","metric":"good","better":"higher","targets":"lacks: Published","runs":1,"read_date":"2026-11-23"'
cp "$D/imp.ok" "$D/improvements.jsonl"
echo "{\"id\":\"a1\",\"loop\":\"up\",$full}" >> "$D/improvements.jsonl"
expect "check passes one full change today"              "chk"
echo "{\"id\":\"a2\",\"loop\":\"down\",\"friction\":\"the fetch timed out on day 21\",$full}" >> "$D/improvements.jsonl"
expect "check passes one open change on each of two loops, the one quoting a 1% line too" "chk && grep -q '2 changes opened today, 5 open' $D/said"
echo "{\"id\":\"a3\",\"loop\":\"up\",$full}" >> "$D/improvements.jsonl"
expect "check fails two open changes on one loop"         "! chk && grep -q 'up has 2 open changes, at most 1' $D/said"
cp "$D/imp.ok" "$D/improvements.jsonl" && echo '{"id":"a4","date":"2026-11-22","loop":"up","pr":"https://github.com/o/r/pull/21"}' >> "$D/improvements.jsonl"
expect "check fails a change that lacks a field, targets included" "! chk && grep -q 'a4 lacks change, trace, hypothesis, metric, better, targets, runs, read_date' $D/said"
for r in 0 4 '"3"'; do
  cp "$D/imp.ok" "$D/improvements.jsonl" && echo "{\"id\":\"a5\",\"loop\":\"up\",${full/\"runs\":1/\"runs\":$r}}" >> "$D/improvements.jsonl"
  expect "check fails runs $r, not 1, 2 or 3"             "! chk && grep -q \"a5 has runs ${r//\"/\'}, not 1, 2 or 3\" $D/said"
done
cp "$D/imp.ok" "$D/improvements.jsonl" && echo "{\"id\":\"a6\",\"loop\":\"off\",$full}" >> "$D/improvements.jsonl"
expect "check fails a change on a loop without Improver on" "! chk && grep -q 'a6 names off' $D/said"

# good_unrelated: e1, e2, e3 and e6 open with it, e4 and e7 add it on a later line, e5's is blank
why=',"good_unrelated":"it only rewords the report"'
{
  c e1 2026-11-09 worse 4 ',"targets":"lacks: Published","runs":1'"$why"
  c e2 2026-11-09 stuck 2 ',"targets":"lacks: Published","runs":2'"$why"
  c e3 2026-11-09 swapped 3 ',"targets":"lacks: Published","runs":3'"$why"
  c e4 2026-11-09 worse 4 ',"targets":"lacks: Published","runs":1'
  c e5 2026-11-09 worse 4 ',"targets":"lacks: Published","runs":1,"good_unrelated":" "'
  c e6 2026-11-09 tally 1 ',"targets":"no post","runs":2'"$why"
  c e7 2026-11-09 tally 1 ',"targets":"no post","runs":2'
  echo "{\"id\":\"e4\"$why}"; echo "{\"id\":\"e7\"$why}"
} > "$D/improvements.jsonl"
python3 fleet/improve_read.py >/dev/null
jq -Rsc '[split("\n")[] | fromjson? | select(.outcome)] | map({(.id): .}) | add' "$D/improvements.jsonl" > "$D/out.json"
expect "good_unrelated: a worse Good is written but doesn't revert" "O '.e1 | [.outcome, .moved, .baseline, .after] == [\"kept\", true, 10, 4] and (.result | endswith(\"Good fell to 4, worse than 10, not counted (good_unrelated)\"))'"
expect "good_unrelated: its target coming back or a lower pass rate still reverts" "O '[.e2.outcome, .e3.outcome] == [\"reverted\", \"reverted\"]'"
expect "good_unrelated added after the opening line, or blank, changes nothing" "O '[.e4, .e5] | all(.outcome == \"reverted\" and (.result | endswith(\"Good fell to 4, worse than 10\")))'"
chk
expect "good_unrelated: a kept change whose Good rose counts no lift, unless it was added later" "O '[.e6, .e7] | all(.outcome == \"kept\" and .after > .baseline)' && [ \"\$(tail -1 $D/said)\" = 'good: 1 higher' ]"

cp "$D/imp.ok" "$D/improvements.jsonl" && jq -c 'select(.loop != "bare")' "$D/kpi.before" > "$K"
expect "check fails with a KPI line missing today"        "! chk && grep -q 'no KPI line today for bare' $D/said"

cp "$D/REGISTRY.md" "$D/reg" && sed -E 's/ [oO]n \|$/ |/' "$D/reg" > "$D/REGISTRY.md"
expect "check fails when it read no loop at all"          "! chk && grep -q 'no loop has Improver on' $D/said"
cp "$D/reg" "$D/REGISTRY.md"

# The page's read: every registered loop's KPI at each build, Improver on or off, and the Good of a check the builder runs
mkdir -p "$D/checks"
printf 'print("posted")\nprint("good: 07 higher 5\\r  ")\n' > "$D/checks/probe.py"
printf 'import sys\nprint("good: " + open(__file__[:-3] + ".total").read().strip() + " total 50")\nsys.exit(1)\n' > "$D/checks/counted.py"
printf 'print("good: 42.5%% higher 40")\n' > "$D/checks/share.py"
printf '| probe | Shop | cloud | routine:probe | daily | | | you | |\n| share | Shop | cloud | routine:share | daily | | | you | |\n| counted | Shop | cloud | routine:counted | daily | | | you | |\n' >> "$D/REGISTRY.md"
b() { echo "$2" > "$D/checks/counted.total"; FLEET_NOW=$1 python3 fleet/fleet.py >/dev/null; }
row() { jq -c --arg l "$1" '.rows[] | select(.loop == $l) | [.kpi, .kpi_value, .kpi_bar, .kpi_attempts, .kpi_since]' "$D/fleet/loops.json"; }
G() { jq -c --arg l "$1" 'select(.loop == $l) | [.date, .check, .total, .value]' "$D/goods.jsonl"; }
cp "$D/imp.before" "$D/improvements.jsonl" && b 2026-11-22T10:00:00 0
expect "Improver off: a Good with a bar is met or below, with no attempts" "[ \"\$(row off)\" = '[\"below\",1,2,null,\"2026-11-01\"]' ]"
expect "Improver on: below counts the improver's attempts, as kpi.jsonl does" "[ \"\$(row down)\" = '[\"below\",50,62,2,\"2026-11-15\"]' ] && [ \"\$(row up)\" = '[\"met\",0.9,0.8,null,null]' ]"
expect "a check the builder runs counts its good: line, as ops-check reads it" "[ \"\$(row probe)\" = '[\"met\",7,5,null,null]' ]"
expect "a share's good: line, % after its value, logs unit %, and a plain one none" "[ \"\$(jq -c 'select(.loop == \"share\" or .loop == \"probe\") | [.loop, .value, .unit]' $D/goods.jsonl | tr -d '\n')\" = '[\"probe\",7,null][\"share\",42.5,\"%\"]' ]"
rm "$D/goods.jsonl"
b 2026-11-10T08:00:00 100; b 2026-11-10T20:00:00 130
expect "the builder logs one Good a loop a day, however often it builds" "[ \"\$(G counted)\" = '[\"2026-11-10T08:00:00\",\"fail\",100,null]' ] && [ \"\$(row counted)\" = '[\"no KPI\",null,null,null,null]' ]"
b 2026-11-16T08:00:00 120
expect "a total with no total 7 days before has no value yet" "[ \"\$(G counted | tail -1)\" = '[\"2026-11-16T08:00:00\",\"fail\",120,null]' ]"
b 2026-11-17T07:00:00 140
expect "a total's value is its gain over the 7 days before, on a failed check too" "[ \"\$(G counted | tail -1)\" = '[\"2026-11-17T07:00:00\",\"fail\",140,40]' ] && [ \"\$(row counted)\" = '[\"below\",40,50,null,\"2026-11-17\"]' ]"

[ "$fail" -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
