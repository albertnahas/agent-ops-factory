#!/usr/bin/env bash
# Checks the fleet builder: it runs with nothing set up, reads a registry and a ledger with junk lines in it, decides
# each status, and writes the data files and a dashboard that carries them.
# Usage: tests/fleet.test.sh   Needs bash, jq and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) H=$(mktemp -d)
export AGENT_OPS_KIT="$PWD/tests/kit"  # the test copy of the kit's question spec, never the real kit
trap 'rm -rf "$AGENT_OPS_DIR" "$H" "$H.reg"' EXIT
# launchctl and crontab stand-ins, so this machine's own jobs stay out of the test: what $AGENT_OPS_DIR/launchctl.txt
# (launchctl list's table) and crontab.txt say
mkdir "$AGENT_OPS_DIR/bin" && export PATH="$AGENT_OPS_DIR/bin:$PATH"
printf '#!/bin/sh\n[ "$1" = list ] && cat "$AGENT_OPS_DIR/launchctl.txt" 2>/dev/null; exit 0\n' > "$AGENT_OPS_DIR/bin/launchctl"
printf '#!/bin/sh\ncat "$AGENT_OPS_DIR/crontab.txt" 2>/dev/null; exit 0\n' > "$AGENT_OPS_DIR/bin/crontab"
printf '#!/bin/sh\ncase "$*" in *ppid*) sed "s/^SELF /$PPID /" "$AGENT_OPS_DIR/tree.txt";; *) cat "$AGENT_OPS_DIR/ps.txt";; esac 2>/dev/null; exit 0\n' > "$AGENT_OPS_DIR/bin/ps"  # and ps: pid, how long it has run; its pid=,ppid= table, SELF the builder's own pid
chmod +x "$AGENT_OPS_DIR/bin/"*
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
L="$AGENT_OPS_DIR/fleet/loops.json"
status() { jq -r --arg l "$1" '.rows[] | select(.loop == $l) | .status' "$L"; }

echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\"}" > "$AGENT_OPS_DIR/fleet.json"
expect "--help prints usage and builds nothing" "python3 fleet/fleet.py --help | grep -q '^usage: fleet.py' && [ ! -e $L ]"
expect "an unknown argument prints usage, exits 2 and builds nothing" 'out=$(python3 fleet/fleet.py --bogus 2>&1 >/dev/null); [ $? -eq 2 ] && [[ $out == usage:* ]] && [ ! -e "$L" ]'
expect "builds with no registry and no ledger" "python3 fleet/fleet.py >/dev/null && jq -e '.rows == []' $L >/dev/null"

day() { date -v-"$1"d +%FT10:00:00 2>/dev/null || date -d "$1 days ago" +%FT10:00:00; }
cat > "$AGENT_OPS_DIR/REGISTRY.md" <<EOF
## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor |
|---|---|---|---|---|---|---|---|---|
| good | Shop | cloud | routine:good | daily | | | you | You |
| broken | Shop | cloud | routine:broken | daily | | | good, heartbeat | good |
| flaky |  | cloud | routine:flaky | daily | | | you | flaky |
| fresh | Blog | cloud | routine:fresh | daily | | | you | ghost |
| reader | Blog | cloud | routine:reader-job | daily | | | routine:good, YOU, flaky, you, reader-job | routine:watched |
| lonely | Blog | cloud | routine:lonely | daily | | | |  |
| watched | Blog | cloud | routine:watched | daily | | | com.me.build | reader |
| jobless | Blog | mac |  | daily | | | |  |

## Services

| Service | Job | What it is |
|---|---|---|
| Build | com.me.build | rebuilds the page |
| Watchman | routine:watchman | watches the watcher |
| Sleeper | routine:sleeper | turned off on claude.ai |
| Gone | routine:gone | deleted on claude.ai |
| Poster | routine:poster | posts, then a check proves it |
EOF
touch -t 202001010000 "$AGENT_OPS_DIR/REGISTRY.md"  # older than every run, so a name with no row is new, not retired
{
  echo "{\"loop\":\"good\",\"date\":\"$(day 1)\",\"subtype\":\"success\",\"cost\":2,\"secs\":90}"
  echo "{\"loop\":\"good\",\"date\":\"$(day 1)\",\"check\":\"pass\",\"detail\":\"report landed\"}"
  echo "{\"loop\":\"broken\",\"date\":\"$(day 1)\",\"check\":\"fail\",\"detail\":\"report missing\",\"value\":50,\"better\":\"higher\",\"bar\":62}"
  for v in fail fail fail pass; do echo "{\"loop\":\"flaky\",\"date\":\"$(day 1)\",\"check\":\"$v\"$([ $v = pass ] && echo ',"value":5,"better":"higher"')}"; done
  echo "{\"loop\":\"stray\",\"date\":\"$(day 1)\",\"check\":\"pass\",\"value\":1,\"better\":\"higher\"}"
  echo "{\"loop\":\"flaky\",\"date\":\"$(day 1)\",\"subtype\":\"success\",\"secs\":NaN}"
  echo "{\"loop\":\"Poster\",\"date\":\"$(day 1)\",\"check\":\"fail\",\"detail\":\"post not on the API\"}"
  echo "{\"loop\":\"stray\",\"date\":\"$(day 1)\",\"subtype\":\"success\"}"
  echo "{\"loop\":\"adhoc\",\"date\":\"$(day 1)\",\"subtype\":\"success\",\"cost\":0.5}"
  printf 'not json\n{}\n'
} > "$AGENT_OPS_DIR/runs.jsonl"
{
  echo '{"id":"c1","date":"2026-11-01","loop":"broken","pr":"https://github.com/o/r/pull/1","change":"Retry the fetch","trace":["https://x/run/1","runs.jsonl:12"],"metric":"pass rate","read_date":"2026-11-15"}'
  echo '{"id":"c2","date":"2026-11-08","loop":"good","change":"Shorter prompt","outcome":"pending"}'
  echo '{"id":"c1","outcome":"kept","moved":true,"result":"pass rate 60% to 90%"}'
  printf 'not json\n{"id":"orphan"}\n'
} > "$AGENT_OPS_DIR/improvements.jsonl"
echo '{"date":"2026-11-22","loop":"good","kpi":"met","value":80,"bar":62}' > "$AGENT_OPS_DIR/kpi.jsonl"  # the improver's journal: the page reads the checks, not this
mkdir -p "$AGENT_OPS_DIR/eval" && echo '{"window":"2026-11-08 to 2026-11-22 at 09:30","floor":{"detection":0.66},"fleet":{"incidents":12,"detected":8,"detection":0.667,"median_hours":2.65,"false_share":0.542},"attention":{"per_day":3.13}}' > "$AGENT_OPS_DIR/eval/result.json"
echo "{\"at\":\"$(date +%FT%T%z | sed 's/\(..\)$/:\1/')\",\"routines\":[$(for r in good broken flaky fresh reader-job lonely watched watchman poster; do printf '{"name":"%s","enabled":true,"cron":"0 6 * * *","next_run_at":null,"last_status":null,"last_finished_at":null},' $r; done)$(printf %s '{"name":"sleeper","enabled":false}')],\"tasks\":[]}" > "$AGENT_OPS_DIR/fleet/cloud.json"

echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\", \"general\": [\"blog\"], \"waiting\": {\"queue\": {\"path\": \"$AGENT_OPS_DIR/QUEUE.md\", \"owner\": \"You\"}}}" > "$AGENT_OPS_DIR/fleet.json"
printf 'due | kind | item | owner | next action | done when | source\n---\n2026-12-01 | decision | Pick a price | You | decide | priced | agent\n' > "$AGENT_OPS_DIR/QUEUE.md"
scope() { jq -r --arg l "$1" '.rows[] | select(.loop == $l) | .scope' "$L"; }

expect "builds with a registry and a junky ledger" "python3 fleet/fleet.py >/dev/null"
expect "a passing check is healthy"            "[ \"\$(status good)\" = healthy ]"
expect "a failed check is failing"             "[ \"\$(status broken)\" = failing ]"
expect "3 of the last 7 failed is flaky"       "[ \"\$(status flaky)\" = chronic ]"
expect "never run is not run yet"              "[ \"\$(status fresh)\" = 'no runs yet' ]"
expect "a ledger name with no row is unregistered" "[ \"\$(status stray)\" = unregistered ]"
expect "an adhoc run is a one-off, not a loop" "[ \"\$(status adhoc)\" = one-off ] && jq -e '.rows[] | select(.loop == \"adhoc\") | .project == \"One-off\" and .cost == 0.5' \"$L\" >/dev/null"
expect "a routine service is read from the snapshot: there, off, gone" "[ \"\$(status Watchman)\" = service ] && [ \"\$(status Sleeper)\" = paused ] && [ \"\$(status Gone)\" = missing ] && jq -e '.rows[] | select(.loop == \"Gone\") | .runtime == \"cloud\" and (.detail | test(\"no routine named gone in the claude.ai snapshot\"))' $L >/dev/null"
expect "a service that logs a failed check is failing, with its pass rate" "[ \"\$(status Poster)\" = failing ] && jq -e '.rows[] | select(.loop == \"Poster\") | .checks == \"0 of 1\" and .detail == \"post not on the API\"' $L >/dev/null"
expect "a loop's last run carries how long it took" "[ \"\$(jq -r '.rows[] | select(.loop == \"good\") | .took' $L)\" = 90 ]"
expect "with no next run from claude.ai, a routine's next run and the four after it are its UTC cron in local time" "[ \"\$(jq -r '.rows[] | select(.loop == \"good\") | \"\\(.next_due) \\(.next_runs)\"' $L)\" = \"\$(python3 -c 'import datetime as dt; n = dt.datetime.now(dt.timezone.utc); d = n.replace(hour=6, minute=0, second=0, microsecond=0); d += dt.timedelta(days=d <= n); print(\" \".join((d + dt.timedelta(days=i)).astimezone().strftime(\"%Y-%m-%dT%H:%M\") for i in range(5)))')\" ]"
expect "a duration that isn't a finite number is left out, so loops.json stays strict JSON" "[ \"\$(jq -r '.rows[] | select(.loop == \"flaky\") | .took' $L)\" = null ] && python3 -c 'import json, sys; json.loads(open(sys.argv[1]).read(), parse_constant=lambda c: sys.exit(1))' $L"
expect "a long check line is cut at a word, with an ellipsis" "[ \"\$(python3 -c 'import sys; sys.path.insert(0, \"fleet\"); from fleet import clip; print(clip(\"numbers in,  every PR graded\", 20))')\" = 'numbers in, every…' ]"
expect "read by is a comma list"            "jq -e '.rows[] | select(.loop == \"broken\") | .read_by == \"good, heartbeat\"' $L >/dev/null"
expect "every cell is a scalar, as on claude.ai" "jq -se 'all(.[].rows[][]; type != \"array\" and type != \"object\")' $L $AGENT_OPS_DIR/fleet/waiting.json >/dev/null"
expect "every registered loop's KPI is read from its checks at each build, as scalar cells; Improver off counts no attempts" "jq -e --arg d \"$(day 1 | cut -c1-10)\" '[.rows[] | select(.loop == \"broken\" or .loop == \"good\" or .loop == \"flaky\" or .loop == \"fresh\" or .loop == \"stray\") | [.loop, .kpi, .kpi_value, .kpi_bar, .kpi_attempts, .kpi_of, .kpi_since, .kpi_better]] | sort == [[\"broken\", \"below\", 50, 62, null, null, \$d, \"higher\"], [\"flaky\", \"measured\", 5, null, null, null, null, \"higher\"], [\"fresh\", \"no KPI\", null, null, null, null, null, null], [\"good\", \"no KPI\", null, null, null, null, null, null], [\"stray\", null, null, null, null, null, null, null]]' $L >/dev/null"
expect "the last day's runs, for the Timeline: each run from its start (logged at its end, less its seconds), with the last check after it, as start|p or f|seconds; with no run lines a check is the run" "D=\$(day 1 | cut -c1-10); FLEET_NOW=\${D}T20:00:00 python3 fleet/fleet.py >/dev/null && jq -e --arg d \$D '[.rows[] | select(.loop == \"good\" or .loop == \"broken\" or .loop == \"flaky\" or .loop == \"fresh\") | .runs_day // \"\"] | (.[0] | test(\"^\\(\$d)T09:58[+-][0-9]{2}:[0-9]{2}[|]p[|]90$\")) and (.[1] | test(\"^\\(\$d)T10:00[+-][0-9]{2}:[0-9]{2}[|]f[|]0$\")) and (.[2] | test(\"^\\(\$d)T10:00[+-][0-9]{2}:[0-9]{2}[|]p[|]0$\")) and .[3] == \"\"' $L >/dev/null; python3 fleet/fleet.py >/dev/null"
expect "the replay eval's latest scores ride in the meta, beside the KPIs" "jq -e '[.meta[] | select(.label | startswith(\"Eval: \"))] == [{\"label\": \"Eval: Replay window\", \"value\": \"2026-11-08 to 2026-11-22 at 09:30\"}, {\"label\": \"Eval: Replay, dashboard\", \"value\": \"catches 67% of real incidents (8 of 12), floor 66% · 54% of its flags are false alarms · flags in 2.65 h (median)\"}, {\"label\": \"Eval: Messages to you\", \"value\": \"3.13 a day\"}]' $L >/dev/null"
C=$AGENT_OPS_DIR/fleet/changes.json
expect "the improver's history: one row a change, the last line for an id wins, newest first" "jq -e '[.rows[] | [.id, .outcome, .moved, .result]] == [[\"c2\", \"pending\", null, null], [\"c1\", \"kept\", true, \"pass rate 60% to 90%\"]]' $C >/dev/null"
expect "a change's trace is one link a line, every cell a scalar" "jq -e '(.rows[] | select(.id == \"c1\") | .trace == \"https://x/run/1\\nruns.jsonl:12\") and all(.rows[][]; type != \"array\" and type != \"object\")' $C >/dev/null"
expect "read by resolves jobs and you, once each" "jq -e '.rows[] | select(.loop == \"reader\") | .read_by == \"good, you, flaky, reader\"' $L >/dev/null"
expect "a service's job names the service"   "jq -e '.rows[] | select(.loop == \"watched\") | .read_by == \"Build\"' $L >/dev/null"
sup() { jq -r --arg l "$1" '.rows[] | select(.loop == $l) | "\(.supervisor) | \(.supervisor_issue)"' "$L"; }
expect "a supervisor is a loop or you; a reader is a loop, a service or you" "[ \"\$(sup broken)\" = 'good | reader heartbeat is not a loop, a service or you' ] && [ \"\$(sup good)\" = 'you | null' ]"
expect "a supervisor's job names its loop"     "[ \"\$(sup reader | cut -d' ' -f1)\" = watched ]"
expect "no supervisor is fine; no reader is flagged" "[ \"\$(sup lonely)\" = 'null | nobody reads it' ]"
expect "a missing supervisor is flagged"       "[ \"\$(sup fresh)\" = 'ghost | supervisor ghost is not a loop in the registry' ]"
expect "a supervision cycle is drawn once, on its first loop" "sup flaky | grep -q 'comes back to it: flaky → flaky' && sup reader | grep -q 'reader → watched → reader' && sup watched | grep -q 'in the cycle through reader'"
expect "a registered row with no job is paused" "[ \"\$(status jobless)\" = paused ]"
expect "the registry-only check names the same issues" "! python3 fleet/fleet.py --check > $AGENT_OPS_DIR/issues && diff <(jq -r '[.rows[] | select(.supervisor_issue) | \"\\(.loop): \\(.supervisor_issue)\"] | join(\"; \")' $L) $AGENT_OPS_DIR/issues"
expect "no reader is an empty cell"           "jq -e '.rows[] | select(.loop == \"lonely\") | .read_by == \"\"' $L >/dev/null"
expect "cost comes from the ledger"            "jq -e '.rows[] | select(.loop == \"good\") | .cost == 2' $L >/dev/null"
expect "a project is its own scope"           "[ \"\$(scope good)\" = Shop ]"
expect "no project is General"                 "[ \"\$(scope flaky)\" = General ]"
expect "a project listed as general is General, any case" "[ \"\$(scope fresh)\" = General ] && [ \"\$(jq -r '.rows[] | select(.loop == \"fresh\") | .project' $L)\" = Blog ]"
expect "an unregistered job is General"        "[ \"\$(scope stray)\" = General ]"
expect "a queue line waits in General"         "jq -e '.rows | length == 1 and .[0].scope == \"General\" and .[0].project == \"\"' $AGENT_OPS_DIR/fleet/waiting.json >/dev/null"
of() { python3 -c "import sys; sys.path.insert(0, 'fleet'); from fleet import scoping, C; C['general'] = ['ops']
print(*scoping([{'Project': p} for p in ('Shop', 'Social algorithms', 'Ops', '')])('$1'), sep='/')"; }
expect "a repo maps to its project, any case"  "[ \"\$(of SHOP)\" = Shop/Shop ]"
expect "punctuation doesn't count"             "[ \"\$(of social-algorithms)\" = 'Social algorithms/Social algorithms' ]"
expect "a repo of a general project is General" "[ \"\$(of ops)\" = Ops/General ]"
expect "a repo of no project is General"       "[ \"\$(of ops-queue)\" = /General ]"
expect "the dashboard carries the data"        "grep -q 'report missing' $AGENT_OPS_DIR/fleet/dashboard.html && grep -q 'dash-one-writer' $AGENT_OPS_DIR/fleet/dashboard.html"
expect "with no chief of staff, every loop escalates to you, unflagged" "jq -e '[.rows[] | select(.project != \"Unregistered\" and .project != \"Service\" and .project != \"One-off\")] | all(.escalates_to == \"you\" and .escalates_default and .escalation_issue == null)' $L >/dev/null"

# Escalation: one chief of staff is the door to you; managers take their project's escalations; break-glass may skip the line.
cat > "$AGENT_OPS_DIR/REGISTRY.md" <<EOF
## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor | Escalates to | Role | Moves |
|---|---|---|---|---|---|---|---|---|---|---|---|
| door | Shop | cloud | routine:door | daily | | | you | | | Master |
| boss | Shop | cloud | routine:boss | daily | | | you | | | manager |
| boss2 | Shop | cloud | routine:boss2 | daily | | | you | | | manager |
| worker | Shop | cloud | routine:worker | daily | | | boss | | | | new_senders |
| lone | Blog | cloud | routine:lone | daily | | | you | | | |
| rogue | Blog | cloud | routine:rogue | daily | | | you | | you | |
| pager | Blog | cloud | routine:pager | daily | | | you | | You | |
| ping | Blog | cloud | routine:ping | daily | | | you | | pong | |
| pong | Blog | cloud | routine:pong-job | daily | | | you | | routine:ping | |
| astray | Blog | cloud | routine:astray | daily | | | you | | nowhere | |
| odd | Blog | cloud | routine:odd | daily | | | you | | | captain |

## Services

| Service | Job | What it is |
|---|---|---|
| stripe | com.me.stripe | watches payments |

## Break-glass

| Who | Why |
|---|---|
| pager | production down |
| com.me.stripe | money at risk, refunds |
| phantom | security |
EOF
python3 fleet/fleet.py >/dev/null
expect "Moves carries the brief input a loop serves; blank is none" "jq -e '[.rows[] | select(.loop == \"worker\" or .loop == \"lone\") | .moves] == [\"new_senders\", null]' $L >/dev/null"
esc() { jq -r --arg l "$1" '.rows[] | select(.loop == $l) | "\(.escalates_to) \(.escalates_default) | \(.escalation_issue)"' "$L"; }
expect "a blank goes to the project's manager"  "[ \"\$(esc worker)\" = 'boss true | null' ]"
expect "a blank with no manager goes to the chief of staff" "[ \"\$(esc lone)\" = 'door true | null' ] && [ \"\$(esc boss | cut -d' ' -f1)\" = door ]"
expect "the chief's blank is you, beside a manager; Role Master reads as chief" "[ \"\$(esc door)\" = 'you true | null' ]"
expect "only the chief of staff and break-glass reach you" "esc rogue | grep -q 'straight to you' && [ \"\$(esc pager)\" = 'you false | null' ]"
expect "a break-glass reason is on its row"      "jq -e '[.rows[] | select(.break_glass)] | map(\"\\(.loop)=\\(.break_glass)\") == [\"pager=production down\", \"stripe=money at risk, refunds\"]' $L >/dev/null"
expect "a service nothing runs is missing, not paused" "jq -e '.rows[] | select(.loop == \"stripe\") | .status == \"missing\" and (.detail | test(\"com.me.stripe\"))' $L >/dev/null"
expect "escalation cycles are flagged, by job too" "esc ping | grep -q 'comes back to it: ping → pong → ping'"
expect "a target that is no loop is flagged"     "esc astray | grep -q 'escalates to nowhere, which is not a loop'"
expect "one manager per project"                "esc boss | grep -q 'Shop has 2 managers' && esc boss2 | grep -q 'Shop has 2 managers'"
expect "a role is chief or manager"             "esc odd | grep -q 'role captain'"
expect "every cell is still a scalar"           "jq -e 'all(.rows[][]; type != \"array\" and type != \"object\")' $L >/dev/null"
expect "the registry-only check names every escalation issue" "! python3 fleet/fleet.py --check > $AGENT_OPS_DIR/issues && diff <(jq -r '[.rows[] | select(.escalation_issue) | \"\\(.loop): \\(.escalation_issue)\"] + [\"phantom: break-glass names no loop or service in the registry\"] | join(\"; \"), \"warning: you: 10 loops name you in Read by, more than 5; let a supervisor loop read most of them\"' $L) $AGENT_OPS_DIR/issues"

# What defines a loop: its charter (from the registry's folder, or a checkout whose path ends with the cell's leading
# folders), the Orders and dated report its charter names, a routine's page, a task's prompt, a job's script.
mkdir -p "$AGENT_OPS_DIR/docs/orders" "$AGENT_OPS_DIR/docs/reports" "$AGENT_OPS_DIR/tasks/nightly" "$AGENT_OPS_DIR/co/shop/docs" "$AGENT_OPS_DIR/co2/shop/docs"
printf '# Ops\n\nNot [orders/x.md] yet: first read [orders/ops.md](./orders/ops.md).\n\n## Steps\n\n`notes/YYYY-MM-DD.md`\n\n## Daily report\n\nWrite `docs/reports/YYYY-MM-DD.md`.\n' > "$AGENT_OPS_DIR/docs/OPS.md"
printf '<!-- mission -->\n## Mission\n\nMore orders.\n\n- **Floor:** at least 30 orders a week\n- **Source:** the orders table\n<!-- /mission -->\n' >> "$AGENT_OPS_DIR/docs/OPS.md"
printf '# Orders\n\nTarget: at least 40 orders a week\n' > "$AGENT_OPS_DIR/docs/orders/ops.md"
touch "$AGENT_OPS_DIR/docs/orders/ops.md" "$AGENT_OPS_DIR/docs/reports/2026-11-20.md" "$AGENT_OPS_DIR/docs/reports/2026-11-21.md" "$AGENT_OPS_DIR/docs/reports/index.md" "$AGENT_OPS_DIR/tasks/nightly/SKILL.md"
cat > "$AGENT_OPS_DIR/REGISTRY.md" <<EOF
## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Checked by |
|---|---|---|---|---|---|---|---|
| ops | Shop | cloud | routine:ops | daily | \`docs/OPS.md\` (the charter) | | you |
| nightly | | app | task:nightly | daily | shop repo | | you |
| bare | | cloud | routine:bare | daily | \`docs/GONE.md\` | | you |
EOF
echo "{\"at\":\"$(date +%FT%T%z | sed 's/\(..\)$/:\1/')\",\"routines\":[{\"id\":\"trig_01abc\",\"name\":\"ops\",\"enabled\":true,\"cron\":null,\"next_run_at\":null,\"last_status\":null,\"last_finished_at\":null}],\"tasks\":[{\"id\":\"nightly\",\"enabled\":true,\"cron\":null,\"next_run_at\":null,\"last_finished_at\":null}]}" > "$AGENT_OPS_DIR/fleet/cloud.json"
echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\", \"tasks\": \"$AGENT_OPS_DIR/tasks\"}" > "$AGENT_OPS_DIR/fleet.json"
python3 fleet/fleet.py >/dev/null
TMP=$(cd "$AGENT_OPS_DIR" && pwd -P)
def() { jq -r --arg l "$1" --arg k "$2" '.rows[] | select(.loop == $l) | .[$k] // ""' "$L" | sed "s|^$TMP/||"; }
expect "Checked by, the column's old name, still reads as Read by" "[ \"\$(def ops read_by)\" = you ]"
expect "a charter is found from the registry's folder"  "[ \"\$(def ops charter)\" = docs/OPS.md ]"
expect "its Orders are the first orders file it names"  "[ \"\$(def ops orders)\" = docs/orders/ops.md ]"
printf '# Orders: ads\n' > "$AGENT_OPS_DIR/docs/orders/ads.md"; sed -i.bak 's|^Not \[orders/x.md\] yet|Ads keep [orders/ads.md](./orders/ads.md). Not [orders/x.md] yet|' "$AGENT_OPS_DIR/docs/OPS.md"; python3 fleet/fleet.py >/dev/null
expect "an Orders file whose title names other loops isn't the citing charter's" "[ \"\$(def ops orders)\" = docs/orders/ops.md ]"
expect "its report is the newest dated file its report section names" "[ \"\$(def ops report)\" = docs/reports/2026-11-21.md ]"
expect "Good is the charter's Floor and its Orders' Target" "[ \"\$(def ops floor)\" = 'at least 30 orders a week' ] && [ \"\$(def ops target)\" = 'at least 40 orders a week' ] && [ -z \"\$(def nightly floor)\" ]"
expect "the Mission is the text inside its charter's mission markers, less its leading Mission heading, none without them" "[ \"\$(def ops mission)\" = \"\$(printf 'More orders.\\n\\n- **Floor:** at least 30 orders a week\\n- **Source:** the orders table')\" ] && [ -z \"\$(def nightly mission)\$(def bare mission)\" ]"
printf '# Orders\n' > "$AGENT_OPS_DIR/docs/orders/ops.md"; python3 -c 'import sys; p=sys.argv[1]; s=open(p).read(); open(p,"w").write(s.replace("<!-- /mission -->\n", "").replace("More orders.\n", "More orders.\n<!-- /mission -->\n"))' "$AGENT_OPS_DIR/docs/OPS.md"; python3 fleet/fleet.py >/dev/null
expect "a Floor outside the mission markers, or no Target, shows nothing" "sed -n '/<!-- \\/mission -->/,\$p' $AGENT_OPS_DIR/docs/OPS.md | grep -q '^- \\*\\*Floor:' && [ -z \"\$(def ops floor)\$(def ops target)\" ]"
expect "the Mission ends at its closing marker" "[ \"\$(def ops mission)\" = 'More orders.' ]"
expect "a routine links to its claude.ai page"   "[ \"\$(def ops prompt)\" = https://claude.ai/code/routines/trig_01abc ]"
expect "a task links to its prompt file"         "[ \"\$(def nightly prompt)\" = tasks/nightly/SKILL.md ]"
expect "a charter cell with no path, or a missing file, links nothing" "[ -z \"\$(def nightly charter)\$(def bare charter)\$(def bare orders)\$(def bare report)\" ]"
expect "every link cell is a scalar"             "jq -e 'all(.rows[][]; type != \"array\" and type != \"object\")' $L >/dev/null"
# Weight: each charter, report folder and memory index against its budget; over budget is listed first
mkdir -p "$AGENT_OPS_DIR/mem/a" "$AGENT_OPS_DIR/mem/b" && printf -- '- one\n- two\n- three\n' > "$AGENT_OPS_DIR/mem/a/MEMORY.md" && printf -- '- one\n' > "$AGENT_OPS_DIR/mem/b/MEMORY.md"
touch "$AGENT_OPS_DIR/docs/reports/2026-11-22-review.md"
echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\", \"tasks\": \"$AGENT_OPS_DIR/tasks\", \"memory\": [\"$AGENT_OPS_DIR/mem/*/MEMORY.md\"], \"budgets\": {\"charter_kb\": 0.1, \"reports\": 2, \"index_lines\": 2}}" > "$AGENT_OPS_DIR/fleet.json"
python3 fleet/fleet.py >/dev/null; W="$AGENT_OPS_DIR/fleet/weight.json"
over() { jq -r '[.rows[] | select(.over) | "\(.kind) \(.size)"] | join(", ")' "$W"; }
expect "weight: a charter, a report folder (dated files only) and a memory index over budget, the one under not" "[ \"\$(over)\" = 'charter 0.3, memory 3, reports 3' ] && jq -e '[.rows[] | select(.kind == \"memory\")] | length == 2' $W >/dev/null"
expect "weight: a dated file with a suffix isn't the latest report" "[ \"\$(def ops report)\" = docs/reports/2026-11-21.md ]"
expect "weight: a memory index carries its KB and KB budget too" "jq -e '[.rows[] | select(.kind == \"memory\") | (.kb | type) == \"number\" and .kb_budget == 20] | all' $W >/dev/null"
expect "weight: a charter names the loops that read it" "jq -e '.rows[] | select(.kind == \"charter\") | .loops == [\"ops\"]' $W >/dev/null"
printf '\nKeep [lessons/ops.md](./lessons/ops.md).\n' >> "$AGENT_OPS_DIR/docs/OPS.md"; mkdir -p "$AGENT_OPS_DIR/docs/lessons" && printf -- '# Lessons\n\n- a\n- b\n- c\nnot a lesson\n' > "$AGENT_OPS_DIR/docs/lessons/ops.md"
echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\", \"tasks\": \"$AGENT_OPS_DIR/tasks\", \"budgets\": {\"lessons\": 2}}" > "$AGENT_OPS_DIR/fleet.json"; python3 fleet/fleet.py >/dev/null
expect "weight: a lessons file the charter names counts its '- ' lines against budgets.lessons" "jq -e '[.rows[] | select(.kind == \"lessons\")] | length == 1 and .[0].size == 3 and .[0].over and .[0].budget == 2 and .[0].loops == [\"ops\"]' $W >/dev/null"
mkdir -p "$AGENT_OPS_DIR/docs/loops" && mv "$AGENT_OPS_DIR/docs/OPS.md" "$AGENT_OPS_DIR/docs/loops/OPS.md" && sed -i.bak 's|docs/OPS.md|docs/loops/OPS.md|' "$AGENT_OPS_DIR/REGISTRY.md"; python3 fleet/fleet.py >/dev/null
expect "a charter in docs/loops/ finds its Orders and lessons one folder up" "[ \"\$(def ops orders)\" = docs/orders/ops.md ] && jq -e '[.rows[] | select(.kind == \"lessons\")] | length == 1' $W >/dev/null"
mv "$AGENT_OPS_DIR/docs/loops/OPS.md" "$AGENT_OPS_DIR/docs/OPS.md" && mv "$AGENT_OPS_DIR/REGISTRY.md.bak" "$AGENT_OPS_DIR/REGISTRY.md"
r=$(mktemp -d) && git -C "$r" init -q -b main main && mkdir "$r/main/docs" && echo x > "$r/main/docs/X.md" && git -C "$r/main" remote add origin https://github.com/o/shop.git && git -C "$r/main" add -A && git -C "$r/main" -c user.name=t -c user.email=t@t commit -qm x && git -C "$r/main" update-ref refs/remotes/origin/main HEAD && git -C "$r/main" branch -q -u origin/main && git -C "$r/main" worktree add -q "$r/aa-wt" -b side 2>/dev/null
expect "a charter in a main checkout and a linked worktree resolves to the main checkout, whatever the hash order" "[ \"\$(cd fleet && for seed in 0 1 2 3 4 5 6 7; do PYTHONHASHSEED=\$seed python3 -c 'import sys; from pathlib import Path; import fleet; r=Path(sys.argv[1]).resolve(); print(fleet.locate(\"\`docs/X.md\`\", \"shop\", {\"shop\": [r / \"aa-wt\", r / \"main\"]}))' \"$r\"; done | sort -u)\" = \"\$(cd $r/main && pwd -P)/docs/X.md\" ]"
rm -rf "$r"
# The prompt builder's questions: the kit's spec, flattened to rows of scalars in its order, choices after their question.
Q="$AGENT_OPS_DIR/fleet/questions.json"
qs() { python3 -c "import sys; sys.path.insert(0, 'fleet'); import fleet; r, p, why = fleet.questions(); print(why or '')"; }
expect "questions follow the spec in order, a row per choice" "python3 -c 'import json,sys; s=json.load(open(\"tests/kit/skills/new-loop/questions.json\")); r=json.load(open(\"$Q\"))[\"rows\"]; sys.exit(0 if [(x[\"form\"],x[\"id\"],x[\"value\"]) for x in r]==[(f,q[\"id\"],v) for f in (\"new\",\"edit\") for q in s[f] for v in [None]+[c[\"value\"] for c in q.get(\"choices\",[])]] and [x[\"route\"] for x in r if x[\"id\"]==\"change\" and x[\"value\"]]==[\"orders\",\"founder\"] else 1)'"
expect "the spec's defaults are never asked" "jq -e '[.rows[].id] | index(\"limits\") == null' $Q >/dev/null"
expect "its prompt lines are in meta, every cell a scalar" "jq -e '([.meta[] | select(.label | startswith(\"prompt \")) | .value] == [\"/demo:new-loop\", \"/demo:new-loop edit\"]) and all(.rows[][]; type != \"array\" and type != \"object\")' $Q >/dev/null"
mkdir -p "$AGENT_OPS_DIR/kit2/skills/new-loop"; jq '.new[0].colour = "red" | .edit[0].kind = "date"' tests/kit/skills/new-loop/questions.json > "$AGENT_OPS_DIR/kit2/skills/new-loop/questions.json"
expect "a spec this build doesn't know asks nothing, and says why" "AGENT_OPS_KIT=$AGENT_OPS_DIR/kit2 python3 fleet/fleet.py 2>&1 >/dev/null | grep -q 'unknown key colour.*unknown kind date' && jq -e '.rows == []' $Q >/dev/null"
expect "no kit, no questions"                     "AGENT_OPS_KIT=$AGENT_OPS_DIR/none python3 fleet/fleet.py >/dev/null 2>&1 && jq -e '.rows == []' $Q >/dev/null"
KIT=${AGENT_OPS_KIT_REAL:-$HOME/.agent-ops/kit}
if [ -f "$KIT/skills/new-loop/questions.json" ]; then
  expect "the installed kit's spec is one this build reads" "[ -z \"\$(AGENT_OPS_KIT=$KIT qs)\" ]"
else echo "skip  the installed kit's spec is one this build reads (no kit at $KIT)"; fi
python3 fleet/fleet.py >/dev/null
touch "$AGENT_OPS_DIR/co/shop/docs/LOOP.md"
loc() { python3 -c "import sys; from pathlib import Path; sys.path.insert(0, 'fleet'); from fleet import locate
co = Path('$AGENT_OPS_DIR'); print(locate('\`$1\`', '$2', {'shop': [co / 'co/shop', co / 'co2/shop']}) or '')" | sed "s|^$TMP/||"; }
expect "leading folders that end a checkout's path drop" "[ \"\$(loc shop/docs/LOOP.md '')\" = co/shop/docs/LOOP.md ]"
expect "a bare name looks in the project's docs" "[ \"\$(loc LOOP.md Shop)\" = co/shop/docs/LOOP.md ] && [ -z \"\$(loc LOOP.md Blog)\" ]"
touch "$AGENT_OPS_DIR/co2/shop/docs/LOOP.md"
expect "two different files are no answer"      "[ -z \"\$(loc LOOP.md Shop)\" ]"
# On GitHub: a file on the default branch links to its page, read from that branch, so an uncommitted report is skipped.
R="$AGENT_OPS_DIR/gh/shop"; mkdir -p "$R/docs/orders" "$R/docs/reports"
cp "$AGENT_OPS_DIR/docs/OPS.md" "$R/docs/OPS.md"; touch "$R/docs/orders/ops.md" "$R/docs/reports/2026-11-20.md"
git -C "$R" init -q && git -C "$R" add -A && git -C "$R" -c user.name=t -c user.email=t@t commit -qm init && git -C "$R" branch -qM main
git -C "$R" remote add origin https://github.com/demo/shop.git && git -C "$R" update-ref refs/remotes/origin/main HEAD && git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
touch "$R/docs/reports/2026-11-21.md"
sed -i.bak 's|`docs/OPS.md` (the charter)|`'"$R"'/docs/OPS.md`|' "$AGENT_OPS_DIR/REGISTRY.md"
python3 fleet/fleet.py >/dev/null
expect "a charter on GitHub links to its page"    "[ \"\$(def ops charter)\" = https://github.com/demo/shop/blob/main/docs/OPS.md ]"
expect "its Orders and report come from the default branch" "[ \"\$(def ops orders)\" = https://github.com/demo/shop/blob/main/docs/orders/ops.md ] && [ \"\$(def ops report)\" = https://github.com/demo/shop/blob/main/docs/reports/2026-11-20.md ]"
w() { python3 -c "import sys; from pathlib import Path; sys.path.insert(0, 'fleet'); from fleet import where; print(where(Path(sys.argv[1])))" "$1"; }
mkdir -p "$R/my notes" && touch "$R/my notes/a.md" && git -C "$R" add -A && git -C "$R" -c user.name=t -c user.email=t@t commit -qm notes && git -C "$R" update-ref refs/remotes/origin/main HEAD
expect "a path with spaces links encoded"        "[ \"\$(w \"$R/my notes/a.md\")\" = https://github.com/demo/shop/blob/main/my%20notes/a.md ]"

touch "$AGENT_OPS_DIR/run.sh"
run() { HOME="$AGENT_OPS_DIR" python3 -c "import sys; sys.path.insert(0, 'fleet'); from fleet import runner; print(runner(sys.argv[1:]) or '')" "$@" | sed "s|^$TMP/||"; }
expect "a job's script is its last argument in your home" "[ \"\$(run /bin/bash \"$AGENT_OPS_DIR/run.sh\" morning)\" = run.sh ] && [ -z \"\$(run /bin/bash -c 'echo hi')\" ]"

# Bad input: one odd line, file or field never stops the build or puts a list in a cell; it's left out, or flagged.
mk() { O=$AGENT_OPS_DIR/case-$1; mkdir -p "$O/fleet" "$O/la" "$O/checks"; echo "{\"launch_agents\": \"$O/la\", \"waiting\": {\"queue\": {\"path\": \"$O/QUEUE.md\", \"owner\": \"You\"}}}" > "$O/fleet.json"; }
build() { AGENT_OPS_DIR=$O FLEET_CONFIG=$O/fleet.json python3 fleet/fleet.py "$@" > "$O/said" 2>&1; }
get() { jq -r --arg l "$1" ".rows[] | select(.loop == \$l) | $2" "$O/fleet/loops.json"; }
reg() { printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor |\n|---|---|---|---|---|---|---|---|---|\n'; printf '%s\n' "$@"; }
row() { echo "| $1 | ${3:-P} | cloud | routine:$1 | daily | | | you | ${2:-} |"; }
routine() { printf '{"name":%s,"enabled":%s,"cron":"0 6 * * *","next_run_at":%s,"last_status":%s,"last_finished_at":%s}' "$1" "${2:-true}" "${3:-null}" "${4:-null}" "${5:-null}"; }
cloud() { echo "{\"at\":\"$(date +%FT%T%z)\",\"routines\":[$1],\"tasks\":${2:-[]}}" > "$O/fleet/cloud.json"; }
scalar() { jq -se 'all(.[].rows[][]; type != "array" and type != "object")' "$O/fleet/loops.json" "$O/fleet/waiting.json" >/dev/null; }
# the first screen's settings: the kinds of queue line it puts first, and the one number each product shows
mk first; printf '2026-12-01 | decision | Pick a name | You | decide | done | agent\n2026-12-01 | security | Rotate the key | You | rotate | done | agent\n2026-12-01 | reply | Answer the shop | You | write | done | agent\n' > "$O/QUEUE.md"
printf '## Registry\n\n| Loop | Project | Runtime | Job | Read by |\n|---|---|---|---|---|\n| till | Shop | cloud | routine:till | you |\n| pen | Blog | cloud | routine:pen | you |\n| app | App | cloud | routine:app | you |\n' > "$O/REGISTRY.md"
first() { jq -e "[.rows[] | select(.kind == \"Queue\") | [.title, .rank]] == $1" "$O/fleet/waiting.json" >/dev/null; }
expect "security lines rank first with no setting, the rest unranked" "build && first '[[\"Pick a name\", null], [\"Rotate the key\", 0], [\"Answer the shop\", null]]'"
jq '.waiting.first = ["reply", "security"] | .products = {Shop: {loop: "till", number: "${} a month"}, Blog: {loop: "till", number: "{} readers"}, App: {}, Shopp: {}}' "$O/fleet.json" > "$O/f" && mv "$O/f" "$O/fleet.json"
expect "waiting.first sets which kinds rank, in its order" "build && first '[[\"Pick a name\", null], [\"Rotate the key\", 1], [\"Answer the shop\", 0]]'"
expect "products: the loop that carries a number says it in the setting's words, the order is kept, every cell a scalar" "jq -e '([.rows[] | select(.headline) | [.loop, .headline]] == [[\"till\", \"\${} a month\"]]) and ([.meta[] | select(.label == \"Products\").value] == [\"[\\\"Shop\\\", \\\"Blog\\\", \\\"App\\\", \\\"Shopp\\\"]\"])' $O/fleet/loops.json >/dev/null && scalar"
expect "a product number that names another project's loop waits on you as a registry issue; a product with none doesn't, unless no loop has that project" "jq -e '[.rows[] | select(.kind == \"Registry\") | .item] | any(test(\"^Blog: its product number\")) and any(test(\"^Shopp: .*no loop has that project\")) and all(test(\"^App\") | not)' $O/fleet/waiting.json >/dev/null"

mk ledger; reg "$(row a)" > "$O/REGISTRY.md"; touch -t 202001010000 "$O/REGISTRY.md"; cloud "$(routine '"a"')"
{ printf '{"loop":"a","date":"%s","check":"fail","detail":"report missing\xe2\x80\xa8really <!--<script>"}\n' "$(day 2)"
  printf '{"loop":"b\xc3\xa9","detail":"x\xc3\n{"loop":["l"],"date":"%s"}\n{"loop":"a","date":20261121}\n' "$(day 1)"
  printf '{"loop":"a","date":"%s","subtype":"success","cost":"1.5","detail":{"x":1}}\n{"loop":12345,"date":"%s","subtype":"success","cost":[1]}\n' "$(day 1)" "$(day 1)"
  printf '{"loop":"a","date":"%s","subtype":"success","cost":1e999}\n{"loop":"a","date":"9999-12-31T23:59:59Z","subtype":"success"}\n' "$(day 3)"
  python3 -c 'print("{\"x\": " + "[" * 100000 + "]" * 100000 + "}")'
  printf '{"loop":"a","date":"%s","check":"pass"}\n' "$(day 9)"
} > "$O/runs.jsonl"
expect "bad bytes, odd types and deep nesting in the ledger don't stop the build" "build && scalar"
expect "a failing check with a U+2028 in its output is still failing" "[ \"\$(get a .status)\" = failing ]"
expect "the latest date is the last run, wherever its line sits" "[ \"\$(get a .last_run)\" = \"\$(day 1 | cut -c1-16)\" ]"
expect "a cost that isn't a finite number counts as 0" "[ \"\$(get a .cost)\" = 0 ]"
expect "a numeric loop name is a string"       "[ \"\$(get 12345 .status)\" = unregistered ] && jq -e 'all(.rows[]; .loop | type == \"string\")' $O/fleet/loops.json >/dev/null"
printf '{"loop":"A","date":"%s","check":"pass"}\n' "$(day 1)" >> "$O/runs.jsonl"; expect "a registry row matches its loop in any case" "build && [ -z \"\$(get A .status)\" ]"
touch "$O/REGISTRY.md"; expect "a loop whose last run is older than the registry's last edit is retired, not unregistered" "build && [ -z \"\$(get 12345 .status)\" ] && [ -n \"\$(get a .status)\" ]"
expect "no text in the data can end the page's script" "grep 'window.FLEET' $O/fleet/dashboard.html | grep -v '<!--' | grep -q 'u003c!--'"

mk tz; reg "$(row a)" > "$O/REGISTRY.md"; cloud "$(routine '"a"')"
printf '{"loop":"a","date":"%s","subtype":"success","cost":1%s}\n' "$(date +%FT%T%z)" "$(printf '0%.0s' $(seq 400))" > "$O/runs.jsonl"
expect "a +0100 offset is read; a 400-digit cost counts as 0" "build && [ \"\$(get a .last_run)\" != null ] && [ \"\$(get a .cost)\" = 0 ]"

mk faces; { printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor | Handle | Avatar |\n|---|---|---|---|---|---|---|---|---|---|---|\n'
  for r in "ops|Foreman|manager" "chief|chief|robot" "dup|foreman|" "clash|ops|" "bad|two words|"; do IFS='|' read -r l h a <<< "$r"
    echo "| $l | P | cloud | routine:$l | daily | | | $( [ $l = chief ] && echo foreman || echo you) | | $h | $a |"; done; } > "$O/REGISTRY.md"
expect "a handle is read lowercase, with its avatar kit" "build && [ \"\$(get ops .handle)/\$(get ops .avatar)\" = foreman/manager ]"
expect "a handle names its loop wherever a loop is named" "[ \"\$(get chief .read_by)\" = ops ]"
expect "a loop may keep its own name as its handle; an unknown kit draws none" "[ \"\$(get chief .handle)/\$(get chief .avatar)\" = chief/null ]"
expect "a taken or malformed handle is dropped" "[ \"\$(get dup .handle)\$(get clash .handle)\$(get bad .handle)\" = nullnullnull ]"
expect "--check fails on each of them" "! build --check && (for l in dup clash bad 'chief: avatar'; do grep -q \"\$l\" \"\$O/said\" || exit 1; done)"
mk spelt; { printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Handle | Stands for |\n|---|---|---|---|---|---|---|---|---|---|\n'
  for r in "ok|help|Handles Every Letter Problem" "pr|patch|PRs Audited, Then Cracks Handled" "none||" "off|dawn|Drops a Wholesome Note" "long|shipped|Sweeps Heals Improves Protects Plus Every Day"; do IFS='|' read -r l h m <<< "$r"
    echo "| $l | P | cloud | routine:$l | daily | | | you | $h | $m |"; done; } > "$O/REGISTRY.md"
expect "a handle carries what it stands for, its capitalised words' initials" "build && [ \"\$(get ok .stands)/\$(get pr .stands)\" = 'Handles Every Letter Problem/PRs Audited, Then Cracks Handled' ] && [ \"\$(get off .stands)\" = 'Drops a Wholesome Note' ]"
expect "once the registry has Stands for, --check fails on a loop with no handle, one longer than 6 letters, or one it doesn't spell" \
  "! build --check && grep -q 'none: it has no handle' \"\$O/said\" && grep -q \"off: its Stands for, Drops a Wholesome Note, doesn't spell DAWN\" \"\$O/said\" && grep -q 'long: its handle is an acronym of 3 to 6 letters' \"\$O/said\" && ! grep -q -e 'ok:' -e 'pr:' \"\$O/said\""
expect "the dashboard draws every kit fleet.py accepts" "[ \"\$(python3 -c 'import sys; sys.path.insert(0, \"fleet\"); from fleet import KITS; print(*sorted(KITS))')\" = \"\$(grep -o '^const KIT = {.*' -A1 fleet/dashboard/index.html | grep -oE '[a-z]+: \\[' | cut -d: -f1 | sort | xargs)\" ]"
expect "the page is under 240,000 bytes, so it stays clear of the store's 262,144-byte cap on one document" "[ \$(wc -c < fleet/dashboard/index.html) -lt 240000 ]"

mk cloud; reg "$(row a)" "$(row b)" "$(row c)" > "$O/REGISTRY.md"
echo "{\"at\":\"$(date -u +%FT%TZ)\",\"routines\":[$(routine '"a"' true null '"CANCELLED"' '"2026-11-21T06:00:00.123456789Z"'),
$(routine '"b"' false '"2026-11-23T06:00:00Z"'),$(routine '"c"' true null '"SUCCEEDED"' '"2026-11-21T06:00:00Z"'),{\"enabled\":true},
{\"name\":5,\"enabled\":true,\"cron\":[\"0 6 * * *\"],\"last_finished_at\":\"2026-11-21T06:00:00Z\"},\"junk\"],\"tasks\":{\"x\":1}}" > "$O/fleet/cloud.json"
expect "a snapshot in any shape builds, Z times too" "build && scalar && [ \"\$(get a .status)\" != stale ]"
expect "a routine's status is read in any case" "[ \"\$(get c .result)\" = pass ]"
expect "a paused loop with a cron has no next run, nor any after it" "[ \"\$(get b '\"\(.status) \(.next_due) \(.next_runs)\"')\" = 'paused null null' ]"
expect "a numeric routine name is a string, a list cron no cell" "[ \"\$(get 5 '.schedule')\" = 'on event' ]"
echo '{}' > "$O/fleet/cloud.json"
expect "an empty snapshot is stale data"       "build && [ \"\$(get a .status)\" = stale ]"
echo "{\"at\":\"$(date +%FT%T)\",\"routines\":[$(routine '"a"')]}" > "$O/fleet/cloud.json"
expect "a snapshot time with no offset is local" "build && [ \"\$(get a .status)\" = 'no runs yet' ]"

mk mac; python3 - "$O/la" <<'P'
import plistlib, sys
for n, pl in {"str": {"Label": "com.t.str", "StartCalendarInterval": {"Hour": "9", "Minute": 0}}, "list": [1, 2],
              "fast": {"Label": 77, "ProgramArguments": ["/bin/echo", 5], "StartInterval": 30, "StandardOutPath": "/"},
              "intv": {"Label": "com.t.intv", "StartInterval": 300}, "exit": {"Label": "com.t.exit", "StartCalendarInterval": {"Hour": 9}},
              "crash": {"Label": "com.t.crash", "KeepAlive": True}, "steady": {"Label": "com.t.steady", "KeepAlive": True},
              "stopped": {"Label": "com.t.stopped", "KeepAlive": True}, "once": {"Label": "com.t.once", "KeepAlive": True}}.items():
    open(f"{sys.argv[1]}/{n}.plist", "wb").write(plistlib.dumps(pl))
P
printf 'PID\tStatus\tLabel\n-\t0\t77\n-\t0\tcom.t.intv\n-\t1\tcom.t.exit\n-\t0\tcom.t.str\n9\t1\tcom.t.crash\n8\t0\tcom.t.steady\n7\t-15\tcom.t.stopped\n6\t1\tcom.t.once\n' > "$O/launchctl.txt"; printf '    9    00:12\n    6 3-02:00:00\n' > "$O/ps.txt"
printf '*/0 * * * * /bin/x.sh\n0 25 * * * /bin/y.sh\n0 22-2 * * * /bin/z.sh\n5 L * * * /bin/w.sh\n0 6 * * * /bin/ok.sh\n0 6 * * * /bin/%s.sh >> /tmp/%s.log\n' "$(printf 'l%.0s' $(seq 300))" "$(printf 'l%.0s' $(seq 300))" > "$O/crontab.txt"
{ reg; for j in fast:77 intv:com.t.intv exit:com.t.exit crash:com.t.crash steady:com.t.steady stopped:com.t.stopped once:com.t.once; do echo "| ${j%%:*} | P | mac | ${j#*:} | daily | | | you | |"; done; } > "$O/REGISTRY.md"
echo "{\"loop\":\"intv\",\"date\":\"$(day 5)\",\"check\":\"pass\"}" > "$O/runs.jsonl"
expect "odd plists and crontab lines, a 300-character script name too, don't stop the build" "build && scalar && [ -z \"\$(get com.t.str .loop)\" ]"
expect "a 5-minute job quiet for 5 days is silent" "[ \"\$(get intv .status)\" = silent ]"
expect "a 30-second interval says so"          "[ \"\$(get fast .next_due)\" = 'every 30 s' ]"
expect "a launchd exit is the exit code"       "get exit .detail | grep -q '^last run exited 1;'"
expect "a kept-alive job running again after exiting 1 crashed, so it fails; one that never failed, was stopped, or has run 3 days since doesn't" "[ \"\$(get crash .status)\" = failing ] && get crash .detail | grep -q 'restarted' && [ \"\$(get steady .result)\$(get stopped .result)\$(get once .result)\" = nullnullnull ]"
expect "a crontab line cron would reject has no next run" "[ \"\$(get cron:x.sh .next_due)\$(get cron:y.sh .next_due)\$(get cron:z.sh .next_due)\$(get cron:w.sh .next_due)\" = nullnullnullnull ] && [ \"\$(get cron:ok.sh .next_due)\" != null ]"

mk qdir; mkdir "$O/QUEUE.md"
expect "a queue path that is a folder is no queue" "build"
mk queue; printf '# Queue\nFormat: due | kind | item\n2026-12-01 | decision | Pick A | B price | You | decide | priced | agent\n2026-12-02 | decision | A \\| B | you | decide | x | agent\n| 2026-12-03 | todo | outer | YOU | do | x | agent |\n | todo | no date | You | do | x | \n' > "$O/QUEUE.md"
W=$O/fleet/waiting.json
expect "a queue line with a stray | is flagged, not dropped; prose with a | is skipped" "build && jq -e '[.rows[] | select(.title | startswith(\"A queue line\"))] | length == 1' $W >/dev/null"
expect "a queue needs no header; \\| is a pipe; outer pipes, blank end cells and owner case are fine" "jq -e '[.rows[].item] | index(\"A | B\") and index(\"outer\") and index(\"no date\") and length == 4' $W >/dev/null"

mk reg; L300=$(printf 'l%.0s' $(seq 300)); echo "open('$O/ran', 'w')" > "$O/pwn.py"
{ reg "$(row dup '' Social-Algorithms)" "| DUP | P | cloud | routine:d2 | daily | | | other | x |" "| x | y | broken | table | P | cloud | routine:e | daily | | | you | |" \
      "$(row sp '' 'Social algorithms')" "$(row pipe '' 'A \| B')" "$(row "$(printf 'u\xe2\x80\xa8v')")" "$(row g '' General) |" "$(row "$L300")" "$(row ../pwn)" \
      "$(row you)" "$(row Nobody)" "$(row 'a b')"
  for l in t2:t1 t1:ta ta:tb tb:tc tc:tb; do row "${l%%:*}" "${l#*:}"; done; } > "$O/REGISTRY.md"
expect "a long name is a loop; an odd or U+2028 name, you or nobody is left out" "build && [ -n \"\$(get \"$L300\" .loop)\" ] && [ -z \"\$(get \"\$(printf 'u\xe2\x80\xa8v')\" .loop)\$(get you .loop)\$(get Nobody .loop)\$(get 'a b' .loop)\" ]"
expect "a loop name with ../ runs no check outside checks/" "[ ! -e $O/ran ]"
expect "two rows with one name in any case are one loop, the first row's" "[ \$(get dup .loop | wc -l) -eq 1 ] && [ -z \"\$(get DUP .loop)\" ] && [ \"\$(get dup .read_by)\" = you ]"
expect "a row with a stray | is left out; \\| is a pipe in a cell" "[ -z \"\$(get x .loop)\" ] && [ \"\$(get pipe .project)\" = 'A | B' ]"
expect "an empty cell past the last header is fine" "[ -n \"\$(get g .loop)\" ]"
expect "spellings of a project share the first; a project called General is General" "[ \"\$(get sp .scope)\" = Social-Algorithms ] && [ \"\$(get g .scope)\" = General ]"
expect "a chain that runs into a supervision cycle is flagged" "get t2 .supervisor_issue | grep -q 'runs into the cycle through tb' && get tc .supervisor_issue | grep -q 'in the cycle through tb'"
build --check
expect "the registry's issues wait on you on the page" "jq -e '[.rows[] | select(.kind == \"Registry\") | .item] | any(test(\"row DUP: a row above\")) and any(test(\"cells under 9 headers\"))' $O/fleet/waiting.json >/dev/null"
expect "--check names a duplicate, a broken row and each cycle once" "grep -q 'row DUP: a row above has this Loop' $O/said && grep -q 'cells under 9 headers' $O/said && [ \$(grep -o 'comes back to it' $O/said | wc -l) -eq 1 ]"
expect "--check names each loop name it leaves out" "grep -q 'row you: a loop name is letters' $O/said && grep -q 'row Nobody: a loop name' $O/said && grep -q 'row a b: a loop name' $O/said"
mk chain; { reg "$(row c1)"; for i in $(seq 2 2000); do echo "| c$i | P | cloud | routine:c$i | daily | | | c$((i - 1)) | c$((i - 1)) |"; done; } > "$O/REGISTRY.md"
expect "--check walks a 2000-deep supervisor and reader chain in a blink" "perl -e 'alarm 3; exec @ARGV' env AGENT_OPS_DIR=$O FLEET_CONFIG=$O/fleet.json python3 fleet/fleet.py --check"
# Design answers: who reads a loop, a charter's pause, interval grace, and what claude.ai and launchd say.
mk readers; { reg "$(row boss)" "| w | P | cloud | routine:w | daily | | | boss, you | boss |" "| self | P | cloud | routine:self | daily | | | self | |" \
  "| r1 | P | cloud | routine:r1 | daily | | | r2 | |" "| r2 | P | cloud | routine:r2 | daily | | | r1 | |" "| ext | P | cloud | routine:ext | daily | | | vendor | |" \
  "| via | P | cloud | routine:via | daily | | | Build | |"
  for i in 1 2 3 4 5; do row "f$i"; done; printf '\n## Services\n\n| Service | Job | What it is |\n|---|---|---|\n| Build | com.b | builds |\n'; } > "$O/REGISTRY.md"
expect "Read by: a self-check, a cycle and a stranger are flagged; a service ends a chain" "build && [ \"\$(get self .supervisor_issue)\" = 'Read by names itself; nobody reads it' ] && [ \"\$(get r1 .supervisor_issue)\" = 'its readers never reach you' ] && [ \"\$(get ext .supervisor_issue)\" = 'reader vendor is not a loop, a service or you' ] && [ \"\$(get via .supervisor_issue)\" = null ]"
expect "a loop with a supervisor loop doesn't also name you" "[ \"\$(get w .supervisor_issue)\" = 'Read by names you, but boss supervises it' ] && [ \"\$(get f1 .supervisor_issue)\" = null ]"
build --check
expect "--check warns when more than 5 loops go straight to you" "grep -q '^warning: you: 7 loops name you in Read by, more than 5' $O/said"
mk fan; { reg; for i in 1 2 3 4 5 6; do row "f$i"; done; } > "$O/REGISTRY.md"
expect "the fan-in warning alone prints and exits 0" "build --check && [ \"\$(cat $O/said)\" = 'warning: you: 6 loops name you in Read by, more than 5; let a supervisor loop read most of them' ]"

mk pause; mkdir "$O/ch"; printf '# P\n\nstatus: paused\n' > "$O/ch/p.md"; printf '# A\n\nstatus: active\n' > "$O/ch/a.md"
reg '| p | P | cloud | routine:p | daily | `ch/p.md` | | you | |' '| a | P | cloud | routine:a | daily | `ch/a.md` | | you | |' > "$O/REGISTRY.md"
cloud "$(routine '"p"' true '"2026-01-01T06:00:00Z"'),$(routine '"a"')"
expect "a charter that says status: paused is paused, not silent" "build && [ \"\$(get p '\"\(.status) \(.next_due)\"')\" = 'paused null' ] && [ \"\$(get a .status)\" = 'no runs yet' ]"

ago() { date -v-"$1"H +%FT%T 2>/dev/null || date -d "$1 hours ago" +%FT%T; }
mk grace; python3 - "$O/la" <<'P'
import plistlib, sys
for n, i in {"five": 300, "hourly": 3600}.items(): open(f"{sys.argv[1]}/{n}.plist", "wb").write(plistlib.dumps({"Label": f"com.t.{n}", "StartInterval": i}))
open(f"{sys.argv[1]}/yr.plist", "wb").write(plistlib.dumps({"Label": "com.t.yr", "StartCalendarInterval": {"Month": 12, "Day": 25, "Hour": 9}}))
P
printf 'PID\tStatus\tLabel\n-\t0\tcom.t.five\n-\t0\tcom.t.hourly\n-\t0\tcom.t.yr\n' > "$O/launchctl.txt"
reg '| five | P | mac | com.t.five | 5 min | | | you | |' '| hourly | P | mac | com.t.hourly | hourly | | | you | |' > "$O/REGISTRY.md"
printf '{"loop":"five","date":"%s","check":"pass"}\n{"loop":"hourly","date":"%s","check":"pass"}\n' "$(ago 2)" "$(ago 2)" > "$O/runs.jsonl"
expect "an interval job is silent after 3 intervals, at least an hour" "build && [ \"\$(get five .status)\" = silent ] && [ \"\$(get hourly .status)\" = healthy ]"
expect "a plist with Month and Day is yearly" "get com.t.yr .schedule | grep -q '^yearly' && [ \"\$(get com.t.yr .cadence)\" = one-off ]"
expect "cadence reads the interval" "[ \"\$(get five .cadence)/\$(get hourly .cadence)\" = 'every 5 min/hourly' ]"
mk rare; python3 - "$O/la" <<'P'
import plistlib, sys
for n in ("idle", "dead", "busy"): open(f"{sys.argv[1]}/{n}.plist", "wb").write(plistlib.dumps({"Label": f"com.t.{n}", "StartInterval": 1800}))
P
printf 'PID\tStatus\tLabel\n-\t0\tcom.t.idle\n-\t0\tcom.t.dead\n-\t0\tcom.t.busy\n' > "$O/launchctl.txt"
reg '| idle | P | mac | com.t.idle | 30 min | | | you | |' '| dead | P | mac | com.t.dead | 30 min | | | you | |' '| busy | P | mac | com.t.busy | 30 min | | | you | |' > "$O/REGISTRY.md"
for h in 88 64 40 16; do printf '{"loop":"idle","date":"%s","subtype":"success","exit":0}\n{"loop":"idle","date":"%s","check":"pass"}\n' "$(ago $h)" "$(ago $h)"; done > "$O/runs.jsonl"
for h in 85 61 37; do printf '{"loop":"dead","date":"%s","check":"pass"}\n' "$(ago $h)"; done >> "$O/runs.jsonl"
for h in 19 18 17 16; do printf '{"loop":"busy","date":"%s","check":"pass"}\n' "$(ago $h)"; done >> "$O/runs.jsonl"
expect "an interval job that logs daily isn't silent between lines, and is past 1.5 of its gaps" "build && [ \"\$(get idle .status)\" = healthy ] && [ \"\$(get dead .status)\" = silent ]"
expect "an interval job that logs every run is still judged on its interval" "[ \"\$(get busy .status)\" = silent ]"
mk uneven; python3 - "$O/la" <<'P'
import datetime as dt, plistlib, sys
wd = lambda k: (dt.date.today() - dt.timedelta(days=k)).isoweekday() % 7
for n in ("ran", "missed"): open(f"{sys.argv[1]}/{n}.plist", "wb").write(plistlib.dumps({"Label": f"com.t.{n}", "StartCalendarInterval": [{"Weekday": wd(4), "Hour": 0, "Minute": 0}, {"Weekday": wd(5), "Hour": 0, "Minute": 0}]}))
P
printf 'PID\tStatus\tLabel\n-\t0\tcom.t.ran\n-\t0\tcom.t.missed\n' > "$O/launchctl.txt"
reg '| ran | P | mac | com.t.ran | two days a week | | | you | |' '| missed | P | mac | com.t.missed | two days a week | | | you | |' > "$O/REGISTRY.md"
at() { date -v-"$1"d +%FT00:01:00 2>/dev/null || date -d "$1 days ago" +%FT00:01:00; }
printf '{"loop":"ran","date":"%s","check":"pass"}\n{"loop":"missed","date":"%s","check":"pass"}\n' "$(at 4)" "$(at 5)" > "$O/runs.jsonl"
expect "a job that ran at its latest fire isn't silent before its next, however uneven its week" "build && [ \"\$(get ran .status)\" = healthy ] && [ \"\$(get missed .status)\" = silent ]"
expect "cadence reads the weekdays" "[ \"\$(get ran .cadence)\" = '2× weekly' ]"
mk retry; python3 - "$O/la" <<'P'
import plistlib, sys
for n in ("quiet", "gone"): open(f"{sys.argv[1]}/{n}.plist", "wb").write(plistlib.dumps({"Label": f"com.t.{n}", "StartCalendarInterval": [{"Minute": 5}, {"Minute": 35}]}))
P
printf 'PID\tStatus\tLabel\n-\t0\tcom.t.quiet\n-\t0\tcom.t.gone\n' > "$O/launchctl.txt"
reg '| quiet | P | mac | com.t.quiet | :05 and :35 | | | you | |' '| gone | P | mac | com.t.gone | :05 and :35 | | | you | |' > "$O/REGISTRY.md"
for h in 97 73 49 25; do printf '{"loop":"quiet","date":"%s","check":"pass"}\n' "$(ago $h)"; done > "$O/runs.jsonl"
for h in 121 97 73 49; do printf '{"loop":"gone","date":"%s","check":"pass"}\n' "$(ago $h)"; done >> "$O/runs.jsonl"
expect "a job that fires every 30 min and logs daily isn't silent 25 hours on, and is past twice its gap" "build && [ \"\$(get quiet .status)\" = healthy ] && [ \"\$(get gone .status)\" = silent ]"
printf '{"loop":"quiet","date":"%s","check":"pass"}\n' "$(ago 300)" "$(ago 60)" "$(ago 36)" > "$O/runs.jsonl"
expect "one long outage in its ledger doesn't buy a dead job weeks of slack" "build && [ \"\$(get quiet .status)\" = silent ]"
mk running; python3 - "$O/la" <<'P'
import plistlib, sys
for n in ("work", "slow", "rest", "self"): open(f"{sys.argv[1]}/{n}.plist", "wb").write(plistlib.dumps({"Label": f"com.t.{n}", "StartCalendarInterval": {"Hour": 9}}))
open(f"{sys.argv[1]}/keep.plist", "wb").write(plistlib.dumps({"Label": "com.t.keep", "KeepAlive": True}))
P
printf 'PID\tStatus\tLabel\n41\t0\tcom.t.work\n43\t0\tcom.t.slow\n-\t0\tcom.t.rest\n42\t0\tcom.t.keep\n44\t0\tcom.t.self\n' > "$O/launchctl.txt"; printf '   41    05:00\n   43    01:00:00\n   42 1-00:00:00\n   44    02:00\n' > "$O/ps.txt"
printf 'SELF 45\n45 44\n44 1\n41 1\n' > "$O/tree.txt"
reg '| work | P | mac | com.t.work | daily | | | you | |' '| slow | P | mac | com.t.slow | daily | | | you | |' '| rest | P | mac | com.t.rest | daily | | | you | |' '| keep | P | mac | com.t.keep | always | | | you | |' '| self | P | mac | com.t.self | daily | | | you | |' > "$O/REGISTRY.md"
for s in 600 900 1200; do for l in work rest; do printf '{"loop":"%s","date":"%s","subtype":"success","exit":0,"secs":%s}\n' $l "$(ago 30)" $s; done; done > "$O/runs.jsonl"
span() { python3 -c 'import datetime as d, json, sys; r = json.load(sys.stdin); print(round((d.datetime.fromisoformat(r["running_until"]) - d.datetime.fromisoformat(r["running_since"])).total_seconds() / 60))' <<<"$(get "$1" .)"; }
expect "a run launchd hasn't ended carries since when and its usual length, trusted to its usual end plus as long again, 30 min at least" "build && [ \"\$(get work .usual_secs)\" = 900 ] && [ \"\$(span work)\" = 45 ]"
expect "one past its usual end, or with none, is trusted 30 min from the build; an ended or kept-alive job isn't running" "[ \"\$(span slow)\" = 90 ] && [ \"\$(get slow .usual_secs)\" = null ] && [ \"\$(get rest .running_since)\$(get keep .running_since)\" = nullnull ] && scalar"
expect "the job running this build isn't shown running, or every page it builds would glow" "[ \"\$(get self .running_since)\" = null ]"
live() { sed 's/^window.FLEET_RUNNING = //; s/;$//' "$O/fleet/running.js" | jq -c "$1"; }
expect "the build writes running.js with the same runs as its rows" "[ \"\$(live '.rows | keys')\" = '[\"slow\",\"work\"]' ] && [ \"\$(live '.rows.work.running_since')\" = \"\$(get work .running_since | jq -R .)\" ]"
rm "$O/fleet/loops.json"; printf 'PID\tStatus\tLabel\n-\t0\tcom.t.work\n43\t0\tcom.t.slow\n-\t0\tcom.t.rest\n42\t0\tcom.t.keep\n44\t0\tcom.t.self\n' > "$O/launchctl.txt"
expect "--running rewrites only running.js, with no git: a run that ended leaves it, one still going stays with its usual length" "PATH=/usr/bin/false-git:\$PATH GIT_DIR=/nonexistent build --running && [ ! -e \"\$O/fleet/loops.json\" ] && [ \"\$(live '.rows | keys')\" = '[\"slow\"]' ] && [ \"\$(live '.rows.slow.usual_secs')\" = null ] && [ -z \"\$(cat \"\$O/said\")\" ]"
expect "--running is in the usage" "python3 fleet/fleet.py --help | grep -q -- '--running'"
mk livenoreg; python3 - "$O/la" <<'P'
import plistlib, sys
open(f"{sys.argv[1]}/digest.plist", "wb").write(plistlib.dumps({"Label": "com.me.digest", "StartCalendarInterval": {"Hour": 9}}))
P
printf 'PID\tStatus\tLabel\n51\t0\tcom.me.digest\n' > "$O/launchctl.txt"; printf '   51    03:00\n' > "$O/ps.txt"; : > "$O/tree.txt"
for s in 700 750 800; do printf '{"loop":"digest","date":"%s","subtype":"success","exit":0,"secs":%s}\n' "$(ago 30)" $s; done > "$O/runs.jsonl"
expect "with no registry, --running names runs as the build does, with their usual length" "build && a=\$(live '.rows | map_values(.usual_secs)') && build --running && [ \"\$(live '.rows | map_values(.usual_secs)')\" = \"\$a\" ] && [ \"\$a\" = '{\"digest\":750}' ]"

mk statuses; reg "$(row run)" "$(row can)" "$(row tmo)" "$(row gone)" "$(row late)" > "$O/REGISTRY.md"
cloud "$(for r in run:running can:cancelled tmo:timed_out; do routine "\"${r%%:*}\"" true null "\"${r#*:}\"" "\"$(day 1)\""; printf ,; done)$(routine '"late"' true "\"$(day 2)\"")"
expect "a running routine isn't failing; cancelled and timed out are" "build && [ \"\$(get run .status)\" != failing ] && [ \"\$(get can .status)\$(get tmo .status)\" = failingfailing ]"
expect "a routine claude.ai doesn't list is missing" "[ \"\$(get gone '\"\(.status) \(.next_due)\"')\" = 'missing null' ]"
expect "a next run claude.ai still had due in the past is silent" "[ \"\$(get late .status)\" = silent ]"

mk none
expect "--check fails with no registry to check" "! build --check && grep -q 'no Registry rows' $O/said"

G=$AGENT_OPS_DIR/memo; git init -q --bare "$G.git" && git clone -q "$G.git" "$G" 2>/dev/null && mkdir "$G/docs"
printf '## Founder decisions\n\n- Price the shop By 2026-12-01\n\n**Decision:**\n\n## Next\n' > "$G/docs/BETS.md"
git -C "$G" add -A && git -C "$G" -c user.name=t -c user.email=t@t commit -qm m && git -C "$G" push -q origin HEAD 2>/dev/null && git -C "$G" remote set-head origin -a >/dev/null
expect "a blank Decision line leaves the memo's decisions open" "[ \"\$(python3 -c \"import sys; sys.path.insert(0, 'fleet'); from fleet import memo_items; print(len(memo_items('o', 'r', '$G', {})))\")\" = 1 ]"
mkdir "$G/bets" && printf '## Founder decisions\n\n- Bet 1: approve? By 2026-11-24\n' > "$G/bets/shop.md"
git -C "$G" add -A && git -C "$G" -c user.name=t -c user.email=t@t commit -qm b && git -C "$G" push -q origin HEAD 2>/dev/null
expect "a memo in bets/ is read too" "python3 -c \"import sys; sys.path.insert(0, 'fleet'); from fleet import memo_items; print([i['where'] for i in memo_items('o', 'r', '$G', {})])\" | grep -q 'r/bets/shop.md'"

mk sync; build; python3 - "$O/fleet" <<'P'
import datetime as dt, hashlib, json, os, sys
d = sys.argv[1]; t = int(dt.datetime.now().timestamp())
for f in ("loops.json", "waiting.json", "changes.json", "questions.json", "talk.json", "costs.json", "code.json"): os.utime(f"{d}/{f}", (t + .5, t + .5))
json.dump({"at": dt.datetime.fromtimestamp(t).isoformat(), "blobs": {"loops": 1, "waiting": 1, "changes": 1, "questions": 1, "talk": 1, "costs": 1, "code": 1},
           "page": hashlib.sha256(open("fleet/dashboard/index.html", "rb").read()).hexdigest()}, open(f"{d}/receipt.json", "w"))
json.dump({"at": dt.datetime.fromtimestamp(t).astimezone().isoformat(), "routines": [], "tasks": []}, open(f"{d}/cloud.json", "w"))
json.dump([], open(f"{d}/actions.json", "w")); json.dump({}, open(f"{d}/applied.json", "w"))
P
sync() { AGENT_OPS_DIR=$O FLEET_CONFIG=$O/fleet.json python3 fleet/sync_check.py > "$O/said" 2>&1; }
expect "a receipt from the second the data was written passes" "sync"
expect "no git history for the registry prints no Good" "! grep -q '^good:' $O/said"
git -C "$O" init -q; touch "$O/REGISTRY.md"; git -C "$O" add REGISTRY.md
GIT_COMMITTER_DATE=$(date -v-1H +%FT%T 2>/dev/null || date -d '1 hour ago' +%FT%T) git -C "$O" -c user.name=t -c user.email=t@t commit -qm old
expect "no registry change after the receipt reports Good 0" "sync && grep -q '^good: 0.0 lower\$' $O/said"
echo x >> "$O/REGISTRY.md"; GIT_COMMITTER_DATE=$(date -v+1H +%FT%T 2>/dev/null || date -d "1 hour" +%FT%T) git -C "$O" -c user.name=t -c user.email=t@t commit -qam new
expect "a registry change after the receipt reports the hours it has waited" "FLEET_NOW=\$(date -v+3H +%FT%T 2>/dev/null || date -d '3 hours' +%FT%T) sync; grep -q '^good: 2\\.[0-9] lower\$' $O/said"
jq '.kit_pull = "fatal: Not possible to fast-forward"' "$O/fleet/receipt.json" > "$O/r" && cp "$O/fleet/receipt.json" "$O/r0" && mv "$O/r" "$O/fleet/receipt.json"
expect "a failed kit pull in the receipt fails the check" "! sync && grep -q \"kit didn't update: fatal\" $O/said"
mv "$O/r0" "$O/fleet/receipt.json"
old=$(python3 -c "import datetime as dt; print((dt.datetime.now().astimezone() - dt.timedelta(hours=25)).isoformat())")
cp "$O/fleet/actions.json" "$O/a0" && echo "[{\"id\": \"x1\", \"key\": \"k\", \"action\": \"dismiss\", \"at\": \"$old\"}]" > "$O/fleet/actions.json"
expect "an action row over 24 hours old that this run didn't apply fails the check" "! sync && grep -q 'waited over 24 hours' $O/said"
echo '{"x1": {"status": "stale", "at": "now"}}' > "$O/fleet/applied.json"
expect "one this run applied passes" "sync"
rm "$O/fleet/actions.json"
expect "a run with no Apply step fails the check" "! sync && grep -q \"Apply step didn't run\" $O/said"
mv "$O/a0" "$O/fleet/actions.json"
jq -c '.rows = [{"loop": "a", "schedule": ["0 6 * * *"]}]' "$O/fleet/loops.json" > "$O/l" && mv "$O/l" "$O/fleet/loops.json" && touch -t "$(date -v-1M +%Y%m%d%H%M 2>/dev/null || date -d '1 minute ago' +%Y%m%d%H%M)" "$O/fleet/loops.json"
expect "the sync check fails on a cell that isn't a scalar" "! sync && grep -q \"isn't a scalar\" $O/said"

# Talk: what loops tell each other, read from their Orders, their latest report, message logs and a file's commits.
mk talk; d1=$(day 1 | cut -c1-10)
reg "| boss | P | cloud | routine:boss | daily | | | you | |" "| shop | P | cloud | routine:shop | daily | \`LOOP.md\` | | boss | boss |" \
    "| shop2 | P | cloud | routine:shop2 | daily | \`LOOP.md\` | | boss | boss |" > "$O/REGISTRY.md"
mkdir -p "$O/orders" "$O/reports" "$O/q"
printf '# Shop\n\nOrders: `orders/shop.md`.\n\n## Report\n\n`reports/YYYY-MM-DD.md`\n' > "$O/LOOP.md"
printf '| Order | Moves | Read date |\n|---|---|---|\n| **Raise the cap** to 5 ([CAP.md](CAP.md)) | sales | 2026-12-01 |\n\n## Changes\n\ndate | why | by\n%s | Cap raised after the read | strategy\n%s | Too old to show | strategy\n' "$d1" "$(day 30 | cut -c1-10)" > "$O/orders/shop.md"
printf '## 1. TLDR\n- fine\n\n## 6. Escalations\n1. **Price** needs the founder\n\n## Orders requests\n- Raise the cap to 8\n' > "$O/reports/$d1.md"
printf -- '---\ntags: [ops]\n---\n# Report\n\n- [x] one\n  - a sub-item\n- **two**\n\n* * *\n\n- three\n- four\n' > "$O/reports/$(day 3 | cut -c1-10).md"; printf '# Report\n\n- old\n' > "$O/reports/$(day 20 | cut -c1-10).md"
{ printf '{"date":"%s","subject":"Three things for you","body":"First, the price.\\n\\nThen the cap.","loop":"shop"}\nnot json\n{"date":"%s","subject":"old"}\n{"date":"%s","subject":["x"]}\n{"date":"%s","subject":"Cap hit","from":"routine:shop2"}\n' "$(day 1)" "$(day 30)" "$(day 1)" "$(day 1)"; } > "$O/sent.jsonl"
printf '{"date":"%s","subject":"%s","body":"Why it matters.","from":"shop"}\n' "$(day 1)" "$(printf 'long %.0s' $(seq 50))" >> "$O/sent.jsonl"
printf '{"date":"%s","subject":"More replies, fewer posts","from":"you","to":"boss","about":"shop"}\n' "$(day 1)" >> "$O/sent.jsonl"
printf '{"date":"%s","subject":"Floor at least 10 -> at least 12: raise it","from":"boss","to":"you","about":"shop2","link":"https://github.com/o/r/commit/abc"}\n' "$(day 1)" >> "$O/sent.jsonl"
git -C "$O/q" init -q && echo line > "$O/q/QUEUE.md" && git -C "$O/q" add -A && git -C "$O/q" -c user.name=t -c user.email=t@t commit -qm "queue: price line"
jq --arg s "$O/sent.jsonl" --arg q "$O/q/QUEUE.md" '.talk = {"logs": [{"path": $s, "to": "you"}], "history": [{"path": $q, "to": "queue", "kind": "queue"}]}' "$O/fleet.json" > "$O/f" && mv "$O/f" "$O/fleet.json"
build; T=$O/fleet/talk.json; t() { jq -e "$1" "$T" >/dev/null; }
expect "talk: a standing order, from the supervisor, once for the loops sharing it, with its read date" "t '[.rows[] | select(.kind == \"order\")] | length == 1 and .[0].from == \"boss\" and .[0].to == \"shop, shop2\" and .[0].read_date == \"2026-12-01\" and .[0].text == \"Raise the cap to 5 (CAP.md)\" and .[0].at == null'"
expect "talk: an Orders change in the window, by its writer; an older one left out" "t '[.rows[] | select(.kind == \"change\")] | length == 1 and .[0].from == \"strategy\" and .[0].at == \"$d1\"'"
expect "talk: the latest report's escalations go up, its Orders requests to the supervisor" "t '[.rows[] | select(.from == \"shop\")] | (map(select(.kind == \"escalation\" and .text == \"Price needs the founder\" and .to != null)) | length == 1) and (map(select(.kind == \"request\" and .to == \"boss\")) | length == 1) and (map(select(.kind == \"report\" and .to == \"boss\")) | length == 2)'"
expect "talk: each report of the last 7 days, for each loop that shares its folder, with its gist: its TL;DR's items, else the file's first 3" "t '[.rows[] | select(.kind == \"report\")] | length == 4 and ([.[].from] | sort) == [\"shop\", \"shop\", \"shop2\", \"shop2\"] and ([.[] | select(.at == \"$d1\") | .detail] | unique) == [\"fine\"] and ([.[] | select(.at != \"$d1\") | .detail] | unique) == [\"one\\ntwo\\nthree\"]'"
expect "talk: a report's gist is its TL;DR's first paragraph when it has no items, else a bold TL;DR line" "printf '# R\\n\\n## TL;DR\\n\\nAll went well.\\n\\n## Escalations\\n- Price\\n' > $O/g1.md && printf '# R\\n\\n**TL;DR:** shipped 1.2.\\n\\n## Escalations\\n- Price\\n' > $O/g2.md && cd fleet && python3 -c 'import sys, pathlib; sys.argv = [\"x\"]; import fleet as f; assert f.gist(pathlib.Path(\"$O/g1.md\")) == (\"All went well.\",) and f.gist(pathlib.Path(\"$O/g2.md\")) == (\"shipped 1.2.\",)'; r=\$?; cd ..; [ \$r = 0 ]"
expect "talk: a logged message keeps its sender, a job label shown as its loop; junk, old and list subjects are left out" "t '[.rows[] | select(.kind == \"message\")] | length == 3 and any(.[]; .from == \"shop\" and .to == \"you\" and .loop == \"shop\") and any(.[]; .from == \"shop2\" and .text == \"Cap hit\")'"
expect "talk: a message keeps its body as its detail, a line with nothing left out has none" "t '[.rows[] | select(.kind == \"message\")] | any(.[]; .text == \"Three things for you\" and .detail == \"First, the price.\\n\\nThen the cap.\") and any(.[]; .text == \"Cap hit\" and .detail == null)'"
expect "talk: a cut subject keeps its whole self in the detail, ahead of the body" "t '[.rows[] | select(.text | startswith(\"long long\"))][0] | (.text | endswith(\"…\")) and (.detail | startswith(\"long long\") and endswith(\"long\\n\\nWhy it matters.\"))'"
expect "talk: a logged line carries its own link, else its log's" "t '[.rows[] | select(.kind == \"note\" and .from == \"boss\")] | length == 1 and .[0].link == \"https://github.com/o/r/commit/abc\" and .[0].loop == \"shop2\"'"
expect "talk: your note on a loop is a note, on that loop, to whoever holds it" "t '[.rows[] | select(.kind == \"note\" and .from == \"you\")] | length == 1 and .[0].from == \"you\" and .[0].to == \"boss\" and .[0].loop == \"shop\" and .[0].text == \"More replies, fewer posts\"'"
expect "talk: a file's commits are news, from no one it can name" "t '[.rows[] | select(.kind == \"queue\")] | length == 1 and .[0].text == \"queue: price line\" and .[0].from == null'"
expect "talk: newest first, standing orders last, every cell a scalar; a loop's lines in its project, the rest General" "t '(.rows | map(.at // \"\") | . == (sort | reverse)) and .rows[-1].at == null and all(.rows[][]; type != \"array\" and type != \"object\") and all(.rows[]; .scope == (if .kind == \"queue\" then \"General\" else \"P\" end))' && t '.meta[] | select(.label == \"Window\") | .value == \"14 days\"'"
expect "talk: the page carries it" "grep -q 'Raise the cap to 5' $O/fleet/dashboard.html"
# PRs a line names: its bare #N read against the GitHub repo its link is in, one query per repo; an issue or a ref in another repo left out
echo cap >> "$O/q/QUEUE.md" && git -C "$O/q" -c user.name=t -c user.email=t@t commit -qam "queue: cap (#7), see #8 and kit#9"
jq '.talk.history[0].link = "https://github.com/o/q/blob/main/QUEUE.md"' "$O/fleet.json" > "$O/f" && mv "$O/f" "$O/fleet.json"
printf '#!/bin/sh\necho "$*" >> "%s/gh.calls"\necho %s\nexit 1\n' "$O" \''{"data":{"repository":{"n7":{"state":"MERGED","isDraft":false},"n8":{}}},"errors":[]}'\' > "$AGENT_OPS_DIR/bin/gh" && chmod +x "$AGENT_OPS_DIR/bin/gh"
build; rm "$AGENT_OPS_DIR/bin/gh"
expect "talk: a line's PRs carry their state, an issue and another repo's ref left out, one gh call per repo" "t '[.rows[] | select(.kind == \"queue\" and (.text | test(\"cap\")))][0].prs == \"o/q#7:merged\"' && t '[.rows[] | select(.prs != null)] | length == 1' && t 'all(.rows[]; has(\"src\") | not)' && [ \$(wc -l < $O/gh.calls) -eq 1 ] && grep -q 'owner: \"o\", name: \"q\"' $O/gh.calls"

# Schedules: the next two fires after 10:00 on Sunday 22 Nov 2026 (or the day given), as crontab reads them.
fires() { python3 -c "import sys, datetime as dt; sys.path.insert(0, 'fleet'); from fleet import cron_spec, fires, nth
g = lambda: fires(cron_spec('$1', $2), dt.datetime(2026, 11, ${3:-22}, 10), 1, 400); print(' '.join(str(nth(g(), i))[:16] for i in range(2)))"; }
expect "names: mon"                            "[ \"\$(fires '0 9 * * mon' False)\" = '2026-11-23 09:00 2026-11-30 09:00' ]"
expect "names: jan"                            "[ \"\$(fires '0 9 1 jan *' False)\" = '2027-01-01 09:00 None' ]"
expect "day or weekday, as cron does"          "[ \"\$(fires '0 9 1 * 1' False 29)\" = '2026-11-30 09:00 2026-12-01 09:00' ]"
expect "day and weekday for an override"       "[ \"\$(fires '0 8 1-7 * 1' True)\" = '2026-12-07 08:00 2027-01-04 08:00' ]"
cad() { python3 -c "import sys; sys.path.insert(0, 'fleet'); from fleet import cron_spec, cadence; print(' / '.join(cadence(cron_spec(e)) for e in sys.argv[1:]))" "$@"; }
expect "cadence names each schedule shape"     "[ \"\$(cad '*/5 * * * *' '* * * * *' '0 * * * *' '0 9,17 * * *' '0 9 * * 1-5' '0 9 1 * *' '0 9 1 1 *' '0 9 * 12 *' '0 9 15 * 1' '0,10,50 * * * *' '0 0,3,6 * * 1-5' '0 9 1 */3 *')\" = 'every 5 min / every minute / hourly / 2× daily / 5× weekly / monthly / yearly / daily in Dec / weekly and monthly / 72× daily / 15× weekly / 4× yearly' ]"
expect "cadence counts a repeated time once"   "[ \"\$(python3 -c \"import sys; sys.path.insert(0, 'fleet'); from fleet import cron_spec, cadence; print(cadence(cron_spec('0 9 * * 1') * 2))\")\" = weekly ]"
expect "a star minute is every minute"         "[ \"\$(fires '* * * * *' False)\" = '2026-11-22 10:01 2026-11-22 10:02' ]"
expect "weekday ranges wrap"                   "[ \"\$(fires '30 6 * * sat-sun' False)\" = '2026-11-28 06:30 2026-11-29 06:30' ]"

# No registry: every job found shows its own health, from launchd, cron's output files and the cloud snapshot.
P=$(tests/health-demo.sh "$H") && L=$H/fleet/loops.json
expect "health: builds with no registry"       "[ -f $P ] && jq -e '.meta[] | select(.label == \"Mode\") | .value == \"health\"' $L >/dev/null"
expect "health: exit 0 with a fresh log ran"   "[ \"\$(status com.example.morning-digest)\" = ran ]"
expect "health: an interval job ran"           "[ \"\$(status com.example.inbox-triage)\" = ran ]"
expect "health: a non-zero exit is failing"    "[ \"\$(status com.example.price-watch)\" = failing ] && [ \"\$(jq -r '.rows[] | select(.loop == \"com.example.price-watch\") | .detail' $L)\" = 'last run exited 1' ]"
expect "health: an old log makes the last run unknown, not silent" "jq -e '.rows[] | select(.loop == \"com.example.weekly-review\") | .status == \"no record\" and .last_run == null and (.detail | test(\"unknown\"))' $L >/dev/null"
expect "health: a routine past its period is silent" "[ \"\$(status competitor-digest)\" = silent ]"
expect "health: a job launchd keeps running is a service" "jq -e '.rows[] | select(.loop == \"com.example.notes-sync\") | .project == \"Service\" and .status == \"service\"' $L >/dev/null"
expect "health: a job run only at login is a service that says so" "jq -e '.rows[] | select(.loop == \"com.example.login-mount\") | .project == \"Service\" and .schedule == \"runs once at login\" and .cadence == \"at login\"' $L >/dev/null"
expect "health: a dated job is a one-off"      "[ \"\$(status com.example.launch-reminder)\" = one-off ]"
expect "health: unloaded and vendor jobs stay out" "! jq -e '.rows[] | select(.loop | test(\"old-experiment|vendor\"))' $L >/dev/null"
expect "health: cron with an output file ran"  "[ \"\$(status cron:backup.sh)\" = ran ]"
expect "health: an output file under a variable the crontab doesn't set has no record" "jq -e '.rows[] | select(.loop == \"cron:photo-sync.sh\") | .status == \"no record\" and (.detail | test(\"PHOTO_LOGS\"))' \$L >/dev/null"
expect "health: a claude -p line is named after its output file, relative to its cd" "[ \"\$(status cron:notes-digest)\" = ran ]"
expect "health: a claude-run line is named after its OPS_LOOP" "[ \"\$(status cron:inbox-zero)\" = 'no record' ]"
expect "health: cron with no output file has no record" "[ \"\$(status cron:feed-poller.py)\" = 'no record' ]"
expect "health: cron names skip shells, @reboot is skipped" "[ \"\$(status cron:never-ran.sh)\" = 'no runs yet' ] && ! jq -e '.rows[] | select(.loop | test(\"on-boot|bash|cd\$\"))' $L >/dev/null"
expect "health: routines show their last status" "[ \"\$(status repo-dependency-check)\" = ran ] && [ \"\$(status release-notes-draft)\" = failing ] && [ -z \"\$(status paused-idea)\" ]"
expect "health: nothing unregistered, no cost or pass rate" "jq -e '[.rows[] | select(.status == \"unregistered\" or .cost != null or .pass_rate != null)] == []' $L >/dev/null"
expect "health: no registry path in the data"  "jq -e '.meta[] | select(.label == \"Registry\") | .value == null' $L >/dev/null"
expect "health: a job named after a ledger loop is that loop" "python3 -c \"import sys; sys.path.insert(0, 'fleet'); from fleet import discovered
j = {k: {'loaded': True, 'vendor': False, 'oneoff': False, 'daemon': False, 'schedule': ''} for k in ('com.me.digest', 'cron:digest.sh')}
l, _ = discovered(j, {}, {}, {'digest': {'last': '2099'}}, '2000'); assert [r['Loop'] for r in l] == ['digest', 'cron:digest.sh'], l\""
expect "health: an exit code with no log time is no record" "[ \"\$(status com.example.cache-warm)\" = 'no record' ]"
expect "health: sh -c, cd and timeout are skipped; &> is an output file" "[ \"\$(status cron:nightly-export.sh)\" = ran ]"
cat > "$H/cron-cases.py" <<'PY'
import sys; from pathlib import Path; sys.path.insert(0, 'fleet'); from fleet import cron_name, cron_output
names = {'cd /a && ./run.sh >> l 2>&1': 'run.sh', 'PATH=/x timeout 60 python3 /o/job.py': 'job.py', 'backup.sh>>/tmp/l 2>&1': 'backup.sh',
         '/bin/sh -lc "cd /x; ./y.sh"': 'y.sh', 'nice -n 5 /x/z.sh > /tmp/out': 'z.sh', 'bash -lc "source ~/.profile; /a/h.sh"': 'h.sh',
         'test -x f && f': 'f', '[ -f x ] && y': 'y', '( cd /a && ./z.sh )': 'z.sh', 'timeout -s KILL 300 x': 'x', 'flock -n lock x': 'x',
         "sh -c 'echo hi; x'": 'x', 'rsync -a src dst': 'rsync', '. ~/.profile && /a/dot.sh': 'dot.sh',
         'flock -n /tmp/lock /a/m.sh': 'm.sh', 'env python3 /o/e.py --out x.txt': 'e.py', '/a/u.sh "unclosed': 'u.sh',
         'npm run build': 'build', 'cd /a && uv run python s.py': 's.py', 'npx tsx /a/job.ts': 'job.ts'}
outs = {'/a/q.sh >> "/t/sp ace/q.log" 2>&1': '/t/sp ace/q.log', 'bash -c "x > inner.log"': str(Path.home() / 'inner.log'),
        'x &> /t/r.log': '/t/r.log', 'x 2> /t/err.log': '/t/err.log', 'x 2>&1 >> /t/o.log': '/t/o.log', 'x 2>&1': 'None',
        'x 2>&1 | tee -a /t/tee.log': '/t/tee.log', 'x >& /t/both.log': '/t/both.log', 'x 3> /t/fd3.log': 'None',
        'x >> $NOPE/a.log': str(Path.home() / '$NOPE/a.log'), 'cd /a && ./x.sh >> log 2>&1': '/a/log',
        'x >> /t/p_$(date +%F).log': '/t/p_$', 'x >> /t/`date`.log': '/t/$.log', 'x >/dev/null 2>>/t/e.log': '/t/e.log',
        'x --days 3 > /t/d.log': '/t/d.log'}
bad = {k: cron_name(k) for k, v in names.items() if cron_name(k) != v} | {k: cron_output(k) for k, v in outs.items() if str(cron_output(k)) != v}
assert not bad, bad
assert str(cron_output('x >> ${L}/a.log', {'L': '/t'})) == '/t/a.log'
PY
expect "cron: names past shells, wrappers, builtins and redirects; output files quoted, relative or &>" "python3 $H/cron-cases.py"
cp -R "$H" "$H.reg" && printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule |\n|---|---|---|---|---|\n| weekly | Ops | mac | com.example.weekly-review | weekly |\n' > "$H.reg/REGISTRY.md"
sed -i.bak "s|$H|$H.reg|g" "$H.reg/fleet.json" "$H.reg/bin/"* && AGENT_OPS_DIR="$H.reg" PATH="$H.reg/bin:$PATH" python3 fleet/fleet.py >/dev/null
expect "with a registry, an old log still means silent" "jq -e '.rows[] | select(.loop == \"weekly\") | .status == \"silent\"' $H.reg/fleet/loops.json >/dev/null"
expect "health: the page is titled Loop health" "grep -q '<title>Loop health</title>' $H/fleet/dashboard.html"

# --apply: the dashboard's actions on a queue in a git repo with a remote. Made-up lines; the owner here is "You"
A=$AGENT_OPS_DIR/apply; git init -q --bare "$A.git" && git clone -q "$A.git" "$A" 2>/dev/null
for c in "user.name t" "user.email t@t" "commit.gpgsign false"; do git -C "$A" config $c; done
cat > "$A/QUEUE.md" <<'EOF'
# Queue
due | kind | item | owner | next action | done when | source
2026-12-01 | press | Renew the domain | You | renew it | renewed | agent
2026-12-02 | decision | Pick a price \| or two | You | decide | decided | founder
2026-12-03 | ops | The chief's own line | chief | work it | done | agent
| 2026-12-04 | ops | A line written as a table row | You | do it | done | agent |
EOF
printf '# Done log\ndate | kind | item | outcome\n' > "$A/DONE.md"
git -C "$A" add -A && git -C "$A" commit -qm queue && git -C "$A" push -q origin HEAD 2>/dev/null
echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\", \"out\": \"$A-out\", \"waiting\": {\"queue\": {\"path\": \"$A/QUEUE.md\", \"owner\": \"You\"}}}" > "$A.json"
FLEET_CONFIG=$A.json python3 fleet/fleet.py >/dev/null
python3 - "$A" <<'P'
import hashlib, json, sys
a = sys.argv[1]; q = open(f"{a}/QUEUE.md").read().split("\n"); key = lambda n: hashlib.sha256(q[n].strip().encode()).hexdigest()
act = lambda i, k, action, at, **x: {"id": i, "key": k, "action": action, "at": f"2026-11-29T09:{at:02d}:00+01:00", **x}
json.dump([act("x1", key(2), "extend", 1, to="2026-12-05"), act("x2", key(3), "dismiss", 2), act("x3", key(4), "dismiss", 3),
           act("x4", "f" * 64, "extend", 4, to="2026-12-09"), act("x5", key(5), "delete", 5), act("x6", key(5), "extend", 6, to="2026-02-30"),
           act("x7", key(5), "dismiss", 7, note="hi"), act("x8", key(5), "extend", 8, to="2026-12-10"), act("x9", key(2), "dismiss", 9)],
          open(f"{a}/actions.json", "w"))
json.dump([act(f"c{i:02d}", "e" * 64, "dismiss", i) for i in range(22)], open(f"{a}/many.json", "w"))
P
key() { python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.argv[1].strip().encode()).hexdigest())' "$1"; }
expect "a queue line you own carries its key, the sha256 of the line, and what the page may do to it" \
  "jq -e --arg k '$(key "$(sed -n 3p "$A/QUEUE.md")")' '[.rows[] | select(.key == \$k)] | length == 1 and .[0].acts == \"dismiss extend\"' $A-out/waiting.json >/dev/null"
expect "only lines you own carry one" "jq -e '[.rows[] | select(.key)] | length == 3' $A-out/waiting.json >/dev/null"
apply() { FLEET_CONFIG=$A.json FLEET_NOW=2026-11-29T10:00:00 python3 fleet/fleet.py --apply "$1" > "$A/res.json" 2> "$A/err"; }
expect "--apply applies, and names each action's result" "apply $A/actions.json && jq -e 'with_entries(.value |= .status) == {x1: \"applied\", x2: \"applied\", x3: \"stale\", x4: \"stale\", x5: \"invalid\", x6: \"invalid\", x7: \"invalid\", x8: \"applied\", x9: \"stale\"} and .x1.key and .x1.to == \"2026-12-05\" and (.x5 | keys) == [\"at\", \"status\"]' $A/res.json >/dev/null"
expect "extend rewrites the due cell only, a table row's too; dismiss takes the line out; the rest stays as written" "diff - $A/QUEUE.md <<'EOF'
# Queue
due | kind | item | owner | next action | done when | source
2026-12-05 | press | Renew the domain | You | renew it | renewed | agent
2026-12-03 | ops | The chief's own line | chief | work it | done | agent
| 2026-12-10 | ops | A line written as a table row | You | do it | done | agent |
EOF"
expect "dismiss moves the line to DONE.md as dropped by the founder, a | in a cell as /" \
  "[ \"\$(tail -1 $A/DONE.md)\" = '2026-11-29 | decision | Pick a price / or two | dropped by the founder from the dashboard' ]"
expect "the chief's counts and the heartbeat's skip it" "python3 -c \"
import re, sys; l = open('$A/DONE.md').read().splitlines()[-1]
f, p = l.split('|', 3), [x.strip() for x in l.split('|')]
sys.exit(not (len(f) == 4 and re.match(r'moot|merged into|dropped|superseded', f[3].strip(), re.I) and len(p) == 4 and re.search(r'moot|merged into|dropped|superseded|already merged', p[3], re.I)))\""
expect "the change is committed and pushed, the tree clean" "[ -z \"\$(git -C $A status --porcelain -- QUEUE.md DONE.md)\" ] && git -C $A.git log -1 --format=%s | grep -q '3 actions from the dashboard'"
expect "at most 20 actions a run, the oldest first" "apply $A/many.json && jq -e 'keys | length == 20 and .[0] == \"c00\" and .[-1] == \"c19\"' $A/res.json >/dev/null"
expect "nothing to do does nothing" "echo '[]' > $A/none.json && apply $A/none.json && jq -e '. == {}' $A/res.json >/dev/null"
git clone -q "$A.git" "$A-2" 2>/dev/null && sed -i.bak 's/renew it |/renew it today |/' "$A-2/QUEUE.md" \
  && git -C "$A-2" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qam remote && git -C "$A-2" push -q 2>/dev/null
sed -i.bak 's/renew it |/renew it soon |/' "$A/QUEUE.md" && cp "$A/QUEUE.md" "$A/q0"
expect "local queue edits that clash with the remote: nothing applied, the edits kept, no conflict markers, a failing exit" \
  "! apply $A/actions.json && [ ! -s $A/res.json ] && cmp -s $A/q0 $A/QUEUE.md && ! grep -q '<<<<<<<' $A/QUEUE.md && grep -q clash $A/err"
git -C "$A" checkout -q -- QUEUE.md && cp "$A/QUEUE.md" "$A/q0" && git -C "$A" remote set-url origin "$A/gone.git"
expect "a repo it can't bring up to date: nothing applied, no results, a failing exit" "! apply $A/actions.json && [ ! -s $A/res.json ] && cmp -s $A/q0 $A/QUEUE.md && grep -q 'up to date' $A/err"

# --apply, loop actions: a rename, a new handle and a new face for a registry row in the same repo. Made-up loops
R=$AGENT_OPS_DIR/rename; git init -q --bare "$R.git" && git clone -q "$R.git" "$R" 2>/dev/null
for c in "user.name t" "user.email t@t" "commit.gpgsign false"; do git -C "$R" config $c; done
cat > "$R/REGISTRY.md" <<'EOF'
## Registry (as of today)

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor | Escalates to | Handle | Avatar |
|---|---|---|---|---|---|---|---|---|---|---|---|
| boss | P | cloud | routine:boss | daily | | | you | | | chief-one | manager |
| com.me.shop | P | cloud | routine:shop | daily | | | Chief-One | chief-one | chief-one | shopkeep | |
| blog | P | cloud | routine:blog | daily | | | boss | boss | | | writer |
EOF
printf '# Queue\ndue | kind | item | owner | next action | done when | source\n' > "$R/QUEUE.md"
git -C "$R" add -A && git -C "$R" commit -qm reg && git -C "$R" push -q origin HEAD 2>/dev/null
echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\", \"out\": \"$R-out\", \"registry\": \"$R/REGISTRY.md\", \"waiting\": {\"queue\": {\"path\": \"$R/QUEUE.md\", \"owner\": \"You\"}}}" > "$R.json"
loopact() { python3 -c 'import json, sys; print(json.dumps([{"id": f"y{i}", "key": k, "action": "loop", "at": f"2026-11-29T09:{i:02d}:00+01:00", "name": n, "handle": h, "avatar": a}
  for i, (k, n, h, a) in enumerate(json.loads(sys.argv[1]))]))' "$1" > "$R/acts.json"; }
rapply() { FLEET_CONFIG=$R.json FLEET_NOW=2026-11-29T10:00:00 python3 fleet/fleet.py --apply "$R/acts.json" > "$R/res.json" 2> "$R/err"; }
loopact '[["boss", "Head office", "captain", "chief 42"], ["ghost", "", "", ""], ["blog", "Shop", "", ""], ["blog", "", "shopkeep", ""],
          ["blog", "", "boss", ""], ["blog", "x|y", "", ""], ["blog", "", "", "pirate 3"], ["com.me.shop", "", "", "scout 1000"]]'
expect "--apply renames a loop, and leaves a stranger stale and a clash or a bad value invalid" \
  "rapply && jq -e 'with_entries(.value |= .status) == {y0: \"applied\", y1: \"stale\", y2: \"invalid\", y3: \"invalid\", y4: \"invalid\", y5: \"invalid\", y6: \"invalid\", y7: \"invalid\"} and .y0.name == \"Head office\"' $R/res.json >/dev/null"
expect "the row gets its Name, Handle and Avatar, a Name column is added, and every cell naming the old handle names the new one" "diff - $R/REGISTRY.md <<'EOF'
## Registry (as of today)

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor | Escalates to | Handle | Avatar | Name |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| boss | P | cloud | routine:boss | daily |  |  | you |  |  | captain | chief 42 | Head office |
| com.me.shop | P | cloud | routine:shop | daily |  |  | captain | captain | captain | shopkeep |  |  |
| blog | P | cloud | routine:blog | daily | | | boss | boss | | | writer |
EOF"
expect "the registry still checks clean, and it is committed and pushed" "FLEET_CONFIG=$R.json python3 fleet/fleet.py --check >/dev/null && [ -z \"\$(git -C $R status --porcelain -- REGISTRY.md)\" ] && git -C $R.git log -1 --format=%s | grep -q '1 action from the dashboard'"
expect "the page gets the name, the handle and the face's kit and look" "FLEET_CONFIG=$R.json python3 fleet/fleet.py >/dev/null && jq -e '.rows[] | select(.loop == \"boss\") | .name == \"Head office\" and .handle == \"captain\" and .avatar == \"chief\" and .look == 42' $R-out/loops.json >/dev/null"
loopact '[["boss", "", "", ""], ["com.me.shop", "shop", "", "writer"]]'
expect "blanks clear a row's cells, a cleared handle's readers name the loop, and a name may be its own short name" "rapply && jq -e '[.[] | .status] == [\"applied\", \"applied\"]' $R/res.json >/dev/null && grep -q '^| com.me.shop | P | cloud | routine:shop | daily |  |  | boss | boss | boss |  | writer | shop |\$' $R/REGISTRY.md"

cat >> "$R/REGISTRY.md" <<'EOF'

## Services

| Service | Job | What it is |
|---|---|---|
| build | com.me.build | builds the page |

## Break-glass

| Who | Why |
|---|---|
| blogger | production down |
EOF
sed -i.bak 's/^| blog | P | cloud | routine:blog | daily | | | boss | boss | | | writer |$/| blog | P | cloud | routine:blog | daily | | | boss | boss | | blogger | writer |/' "$R/REGISTRY.md" && rm "$R/REGISTRY.md.bak"
git -C "$R" commit -qam services && git -C "$R" push -q 2>/dev/null
loopact '[["blog", "Diary", "scribe", "writer 5"]]'
expect "the last Registry row renames with tables below it, and break-glass follows its new handle" \
  "rapply && jq -e '.y0.status == \"applied\"' $R/res.json >/dev/null && grep -q '^| blog | P | cloud | routine:blog | daily |  |  | boss | boss |  | scribe | writer 5 | Diary |\$' $R/REGISTRY.md && grep -q '^| scribe | production down |\$' $R/REGISTRY.md && FLEET_CONFIG=$R.json python3 fleet/fleet.py --check >/dev/null"
echo '[{"id": "s0", "key": "blog", "action": "loop", "at": "2026-11-29T09:00:00+01:00", "name": "Diary", "handle": "scribe", "stands": "Some Craft In Bold Easy words", "avatar": "writer 5"}]' > "$R/acts.json"
cp "$R/REGISTRY.md" "$R/r0"
expect "a Stands for that would leave other loops without a handle is invalid, and the registry stays as it was" "rapply && jq -e '.s0.status == \"invalid\" and .s0.stands == \"Some Craft In Bold Easy words\"' $R/res.json >/dev/null && cmp -s $R/r0 $R/REGISTRY.md"
expect "a loop action may carry stands: one plain line, no | or newline, at most 80 characters" "python3 -c 'import sys; sys.path.insert(0, \"fleet\"); from fleet import action_ok as ok; a = {\"id\": \"i\", \"key\": \"blog\", \"action\": \"loop\", \"at\": \"2026-11-29T09:00:00+01:00\", \"name\": \"\", \"handle\": \"ask\", \"avatar\": \"\"}; sys.exit(not (ok(a) and ok({**a, \"stands\": \"Answers Seekers Kindly\"}) and not any(ok({**a, \"stands\": s}) for s in (\"A|S\", \"Ask\\n| evil |\", \"S\" * 81))))'"

# --apply, notes: yours on a loop, left in its supervisor's inbox by a wake that never starts it. A stub wake
printf '#!/bin/sh\n[ "$1" = down ] && exit 1\nprintf "%%s|%%s|%%s|%%s|%%s|%%s\\n" "$WAKE_FROM" "$WAKE_ABOUT" "$WAKE_START" "$1" "$2" "$3" >> %s/woke\n' "$R" > "$R/wake"; chmod +x "$R/wake"
jq --arg w "$R/wake" '.notes = {"to": "boss", "wake": $w}' "$R.json" > "$R.n" && mv "$R.n" "$R.json"
python3 -c 'import json; print(json.dumps([{"id": f"n{i}", "key": k, "action": "note", "at": f"2026-11-29T09:{i:02d}:00+01:00", "text": t} for i, (k, t) in enumerate(
  [("blog", "  More replies, **fewer** posts.\nKeep the tone."), ("ghost", "hi"), ("blog", "   "), ("blog", "x" * 2001)])] + [{"id": "n9", "key": "blog", "action": "note", "at": "2026-11-29T09:09:00+01:00", "text": "hi", "to": "x"}]))' > "$R/acts.json"
head=$(git -C "$R" rev-parse HEAD)
expect "--apply leaves a note on a registry loop with its supervisor, from you, about the loop, never starting it; a stranger is stale, a blank, long or odd row invalid" \
  "rapply && jq -e 'with_entries(.value |= .status) == {n0: \"applied\", n1: \"stale\", n2: \"invalid\", n3: \"invalid\", n9: \"invalid\"} and .n0.key == \"blog\" and .n0.action == \"note\"' $R/res.json >/dev/null && [ \"\$(cat $R/woke)\" = \"\$(printf 'you|blog|0|boss|More replies, fewer posts. Keep the tone.|More replies, **fewer** posts.\\nKeep the tone.')\" ]"
expect "a note changes no file and commits nothing" "[ \"\$(git -C $R rev-parse HEAD)\" = $head ] && [ -z \"\$(git -C $R status --porcelain -uno)\" ]"
jq '.notes.to = "down"' "$R.json" > "$R.n" && mv "$R.n" "$R.json"; python3 -c 'import json; print(json.dumps([{"id": "n0", "key": "blog", "action": "note", "at": "2026-11-29T09:00:00+01:00", "text": "hi"}]))' > "$R/acts.json"
expect "a note wake refuses has no result, so it waits for the next run" "rapply && jq -e '. == {}' $R/res.json >/dev/null && grep -q 'not left' $R/err"
jq 'del(.notes)' "$R.json" > "$R.n" && mv "$R.n" "$R.json"
expect "with no notes set up, a note is invalid" "rapply && jq -e '.n0.status == \"invalid\"' $R/res.json >/dev/null"

# Parent: one cell sets Read by, Supervisor and Escalates to. Made-up loops
cat > "$H/parent.py" <<'PY'
import sys; sys.path.insert(0, "fleet"); import fleet as f
row = lambda loop, parent, **k: {"Loop": loop, "Job": f"routine:{loop}", "Project": k.get("project", "P"), "Parent": parent, **{c: v for c, v in k.items() if c != "project"}}
reg = [row("boss", "you", Role="chief"), row("ops", "boss", Role="manager", Handle="opsy"), row("fix", "opsy"), row("digest", "boss", **{"Delivers to": "you"}),
       row("orphan", ""), row("rogue", "you"), row("a", "b"), row("b", "a")]
out = f.links(reg, [], [])[0]
for l in ("boss", "ops", "fix", "digest", "orphan", "rogue", "a"):
    v = out[l]; print(l, v["parent"], v["read_by"], v["supervisor"], v["escalates_to"], v["delivers_to"], "|", v["supervisor_issue"], "|", v["escalation_issue"])
text = "## Registry\n\n| Loop | Job | Parent | Delivers to | Handle |\n|---|---|---|---|---|\n| ops | j | boss |  | opsy |\n| fix | j | opsy | opsy |  |\n"
print(f.recast(text, "ops", {"Handle": "lead"}, rename=("opsy", "lead")).split("\n")[-2])
PY
R2=$AGENT_OPS_DIR/parentreg; mkdir -p "$R2"
printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Parent | Delivers to | Role |\n|---|---|---|---|---|---|---|---|---|---|\n| boss | P | cloud | routine:boss | daily | | | you | | chief |\n| digest | P | cloud | routine:digest | daily | | | boss | you | |\n' > "$R2/REGISTRY.md"
echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\", \"out\": \"$R2/out\", \"registry\": \"$R2/REGISTRY.md\"}" > "$R2.json"
expect "the page's rows carry parent and delivers_to" "FLEET_CONFIG=$R2.json python3 fleet/fleet.py >/dev/null && jq -e '[.rows[] | select(.loop == \"digest\" or .loop == \"boss\") | [.loop, .parent, .delivers_to]] | sort == [[\"boss\", \"you\", null], [\"digest\", \"boss\", \"you\"]]' $R2/out/loops.json >/dev/null"
expect "Parent sets all three links, a handle resolves, and Delivers to rides along" "diff <(python3 $H/parent.py) - <<'EOF'
boss you you you you None | None | None
ops boss boss boss boss None | None | None
fix ops ops ops ops None | None | None
digest boss boss boss boss you | None | None
orphan None  None ops None | nobody reads it | None
rogue you you you you None | None | escalates straight to you; only the chief of staff and break-glass loops may
a b b b b None | supervision comes back to it: a → b → a; its readers never reach you | escalation comes back to it: a → b → a
| fix | j | lead | lead |  |
EOF"

# Cost: the costs rows sum to COSTS.md's numbers, by week, model and failure; a run over 3x its usual is flagged. Made-up loops
K=$AGENT_OPS_DIR/cost; mkdir -p "$K"
printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by |\n|---|---|---|---|---|---|---|---|\n| alpha | Shop | cloud | routine:alpha | daily | | | you |\n| beta | Blog | cloud | routine:beta | daily | | | you |\n| gamma | Blog | cloud | routine:gamma | daily | | | you |\n| delta | Blog | cloud | routine:delta | daily | | | you |\n| omega | Blog | cloud | routine:omega | daily | | | you |\n| theta | Blog | cloud | routine:theta | daily | | | you |\n' > "$K/REGISTRY.md"
echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\", \"home\": \"$K\"}" > "$K/fleet.json"
python3 - "$K/runs.jsonl" <<'P'
import datetime as dt, json, sys
now = dt.datetime.now().replace(microsecond=0)
at = lambda days: (now - dt.timedelta(days=days)).isoformat()
run = lambda loop, days, cost, **k: {"loop": loop, "date": at(days), "subtype": "success", "exit": 0, "cost": cost, **k}
rows = [run("alpha", 1, 0.4, models={"claude-opus-5-5": 0.3, "claude-haiku-5-5": 0.1}), {"loop": "alpha", "date": at(1), "check": "pass"},
        run("alpha", 2, 1.0, exit=1), run("alpha", 8.5, 2), run("alpha", 20, 3), run("alpha", 40, 9),
        *[run("beta", d, 1) for d in (12, 11, 10, 9, 8)], run("beta", 0.5, 5, models={"claude-sonnet-5-5": 2, "odd": "x"}),
        *[run("gamma", d, 1, models={"claude-opus-5-6": 1}) for d in (12, 11, 10, 9, 8)], run("gamma", 0.5, 5, models={"claude-opus-5-6": 1.5, "claude-fable-5-2": 3.5}),
        *[run("delta", d + .5, 1) for d in range(40, 15, -1)], *[run("delta", d + .5, 4) for d in range(15, 1, -1)], run("delta", 0.5, 5),
        *[run("omega", d + .5, 6 if d == 9 else 1) for d in (12, 11, 10, 9, 8, 7)], run("omega", 0.5, 5),
        *[run("theta", d, 13, models={"claude-fable-5-2": 10, "claude-sonnet-5-5": 3}) for d in (12, 11, 10, 9, 8)], run("theta", 0.5, 56, models={"claude-fable-5-2": 50, "claude-sonnet-5-5": 6}),
        run("adhoc", 3, 0.5), {"loop": "heartbeat", "date": at(0.1), "check": "pass", "detail": "0 alert(s)"}]
open(sys.argv[1], "w").write("".join(json.dumps(r) + "\n" for r in rows))
P
AGENT_OPS_ADVISOR=fable FLEET_CONFIG=$K/fleet.json python3 fleet/fleet.py >/dev/null
KC=$K/fleet/costs.json
sum() { jq "[.rows[] | select($1) | .$2] | add // 0 | . * 100 | round / 100" "$KC"; }
expect "a week's cost splits by model as claude-run logged it, an older run is model unknown" \
  "jq -e '[.rows[] | select(.loop == \"alpha\" and .period == \"this week\") | {(.model): .cost}] | add == {\"claude-opus-5-5\": 0.3, \"claude-haiku-5-5\": 0.1, \"unknown\": 1}' $KC >/dev/null"
expect "each run counts once, on its costliest model; a failed run's cost is wasted" \
  "[ \"\$(sum '.loop == \"alpha\" and .period == \"this week\"' runs) \$(sum '.loop == \"alpha\"' failed) \$(sum '.loop == \"alpha\"' wasted)\" = '2 1 1' ] && jq -e '[.rows[] | select(.model == \"claude-haiku-5-5\")][0].runs == 0' $KC >/dev/null"
expect "last week and 30 days are rolling windows; a run older than 30 days is left out" \
  "[ \"\$(sum '.loop == \"alpha\" and .period == \"last week\"' cost) \$(sum '.loop == \"alpha\"' cost)\" = '2 6.4' ]"
expect "a model with no number is left out and the run's cost stays whole" "jq -e '[.rows[] | select(.loop == \"beta\" and .period == \"this week\")] | map(.model) == [\"claude-sonnet-5-5\"] and .[0].cost == 5' $KC >/dev/null"
expect "rows carry their loop's project and scope; a run by hand is One-off; the heartbeat isn't in it" \
  "jq -e '([.rows[] | select(.loop == \"alpha\")][0] | .project == \"Shop\" and .scope == \"Shop\") and ([.rows[] | select(.loop == \"adhoc\")][0].project == \"One-off\") and all(.rows[]; .loop != \"heartbeat\")' $KC >/dev/null"
expect "a last run over 3x its usual carries both costs; others carry none" \
  "jq -e '[.rows[] | select(.loop == \"beta\" or .loop == \"alpha\") | [.loop, .spike_cost, .usual_cost]] | sort == [[\"alpha\", null, null], [\"beta\", 5, 1]]' $K/fleet/loops.json >/dev/null"
expect "a last run isn't flagged when only its advisor cost more, on a level held for 14 runs or on one reached lately" \
  "jq -e '[.rows[] | select(.loop == (\"gamma\", \"delta\", \"omega\")) | .spike_cost] == [null, null, null]' $K/fleet/loops.json >/dev/null"
expect "a model every run used counts in full, the advisor's too" "jq -e '.rows[] | select(.loop == \"theta\") | [.spike_cost, .usual_cost] == [56, 13]' $K/fleet/loops.json >/dev/null"
expect "the dashboard carries the costs rows" "grep -q '\"costs\": {\"rows\": \[{\"loop\"' $K/fleet/dashboard.html"
HB=${KIT_HEARTBEAT:-$HOME/.agent-ops/kit/bin/heartbeat.py}
if [ -f "$HB" ]; then
  AGENT_OPS_DIR=$K AGENT_OPS_NOTIFY=true python3 "$HB" >/dev/null 2>&1
  expect "every loop's 7- and 30-day cost equals the heartbeat's COSTS.md" "diff <(sed -n 's/^| \([^ ]*\) | .* | \\\$\([0-9.]*\) | \\\$\([0-9.]*\) | [^|]* |$/\1 \2 \3/p' $K/COSTS.md | awk '\$3 > 0' | sort) <(jq -r '.rows | group_by(.loop)[] | [.[0].loop, ([.[] | select(.period == \"this week\") | .cost] | add // 0), (map(.cost) | add)] | \"\(.[0]) \(.[1]*100|round/100|tostring) \(.[2]*100|round/100|tostring)\"' $KC | awk '{printf \"%s %.2f %.2f\n\", \$1, \$2, \$3}' | sort)"
else echo "skip  COSTS.md parity: no heartbeat at $HB (set KIT_HEARTBEAT)"; fi

[ "$fail" -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
