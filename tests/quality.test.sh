#!/usr/bin/env bash
# Checks Quality, the score agent-ops-kit's bin/score logs to quality.jsonl: it rides on each loop's row, the improver reads
# each loop's fails as targets, and a change is reverted when Quality drops or its target criterion keeps failing.
# Usage: tests/quality.test.sh   Needs bash, jq and python3. Writes only to a temp folder; a gh stand-in answers for the PRs.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-11-22T10:00:00
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" && export PATH="$D/bin:$PATH"
printf '#!/bin/sh\nexit 0\n' > "$D/bin/crontab"
printf '#!/bin/sh\necho %s\n' "'{\"state\":\"MERGED\",\"mergedAt\":\"2026-11-10T12:00:00Z\"}'" > "$D/bin/gh"
chmod +x "$D/bin/"*
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo "{\"launch_agents\": \"$D/none\", \"tasks\": \"$D/none\"}" > "$D/fleet.json"
cat > "$D/REGISTRY.md" <<'EOF'
## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Improver |
|---|---|---|---|---|---|---|---|---|
| tasty | Shop | cloud | routine:tasty | daily | | | you | on |
| bland | Shop | cloud | routine:bland | daily | | | you | on |
| stale | Shop | cloud | routine:stale | daily | | | you | on |
| plain | Shop | cloud | routine:plain | daily | | | you | on |
EOF
# A passing check and a Quality line each day from 1 to 21 Nov. From the 10th: tasty's Quality rises from 60 to 90 and its
# `signed` criterion stops failing; bland's drops from 80 to 50; stale's stays at 70 but `signed` keeps failing; plain has none.
python3 - "$D" <<'EOF'
import json, sys
d = sys.argv[1]
runs, quality = [], []
for day in range(1, 22):
    at = f"2026-11-{day:02d}T12:00:00"
    for loop in ("tasty", "bland", "stale", "plain"): runs.append({"loop": loop, "date": at, "check": "pass", "value": 5, "better": "higher"})
    late = day >= 10
    qat = f"2026-11-{day:02d}T12:05:00"  # bin/score logs after ops-check, so each Quality line lands minutes after its check
    quality += [{"loop": "tasty", "date": qat, "rubric": "pitch", "quality": 90 if late else 60, "bar": 80, "failed": [] if late else ["signed"], "advisory": ["quotable"]},
                {"loop": "bland", "date": qat, "rubric": "pitch", "quality": 50 if late else 80, "bar": 80, "failed": ["length"] if late else []},
                {"loop": "stale", "date": qat, "rubric": "pitch", "quality": 70, "bar": 80, "failed": ["signed"]}]
open(f"{d}/runs.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in runs))
open(f"{d}/quality.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in quality) + "not json\n")
c = lambda i, loop, target: {"id": i, "date": "2026-11-09", "loop": loop, "pr": f"https://github.com/o/r/pull/{i}", "change": "c",
                              "metric": "good", "better": "higher", "targets": target, "runs": 2}
one = lambda i, loop, target: {**c(i, loop, target), "runs": 1}
quality += [{"loop": "late", "date": "2026-11-10T13:30:00", "rubric": "pitch", "quality": 10, "bar": 80, "failed": ["signed"]},  # checked before the merge (13:00 local), scored after it
            {"loop": "late", "date": "2026-11-11T12:05:00", "rubric": "pitch", "quality": 40, "bar": 80, "failed": ["signed"]}]
for day in range(1, 22): runs.append({"loop": "late", "date": f"2026-11-{day:02d}T12:00:00", "check": "pass"})
open(f"{d}/runs.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in runs))
open(f"{d}/quality.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in quality) + "not json\n")
open(f"{d}/improvements.jsonl", "w").write("".join(json.dumps(r) + "\n" for r in (c("q1", "tasty", "SIGNED"), c("q2", "bland", "lacks"), c("q3", "stale", "signed"),
    one("q4", "late", "signed"), one("q5", "plain", "signed"), {**c("q6", "bland", "lacks"), "good_unrelated": "it only rewords the report"})))
EOF

python3 fleet/fleet.py >/dev/null
row() { jq -c --arg l "$1" '.rows[] | select(.loop == $l) | [.quality, .quality_bar, .quality_failed, .quality_advisory, .quality_as_of, .quality_rubric]' "$D/fleet/loops.json"; }
expect "a loop's row carries its latest Quality, bar, counted and advisory fails" "[ \"\$(row tasty)\" = '[90,80,null,\"quotable\",\"2026-11-21\",\"pitch\"]' ] && [ \"\$(row stale)\" = '[70,80,\"signed\",null,\"2026-11-21\",\"pitch\"]' ]"
expect "a loop no rubric grades has no Quality" "[ \"\$(row plain)\" = '[null,null,null,null,null,null]' ]"

python3 fleet/improve_read.py --json > "$D/read.json"
O() { jq -Rsc '[split("\n")[] | fromjson? | select(.outcome)] | map({(.id): .}) | add' "$D/improvements.jsonl" | jq -e "$1" >/dev/null; }
expect "kept: its target criterion stopped failing (matched ignoring case) and Quality rose" "O '.q1 | .outcome == \"kept\" and .quality_before == 60 and .quality_after == 90 and (.result | endswith(\"Quality no worse than 60\"))'"
expect "reverted: Quality fell below the worst before, with checks and Good unchanged" "O '.q2 | .outcome == \"reverted\" and .pass_rate_after == 1 and (.result | endswith(\"Quality fell to 50, worse than 80\"))'"
expect "reverted: a lower Quality, on a change that opened with good_unrelated too" "O '.q6 | .outcome == \"reverted\" and (.result | endswith(\"Quality fell to 50, worse than 80\"))'"
expect "reverted: its target criterion still fails in the window" "O '.q3 | .outcome == \"reverted\" and (.result | contains(\"came back in 2 of 2 runs\"))'"
expect "--json gives each loop's Quality and how often each counted criterion failed in its last 7 runs" "jq -e '.quality == {\"tasty\":{\"quality\":90,\"bar\":80,\"as_of\":\"2026-11-21\",\"rubric\":\"pitch\",\"runs\":7,\"fails\":{}},\"bland\":{\"quality\":50,\"bar\":80,\"as_of\":\"2026-11-21\",\"rubric\":\"pitch\",\"runs\":7,\"fails\":{\"length\":7}},\"stale\":{\"quality\":70,\"bar\":80,\"as_of\":\"2026-11-21\",\"rubric\":\"pitch\",\"runs\":7,\"fails\":{\"signed\":7}}}' $D/read.json >/dev/null"
expect "runs=1: the run's Quality, logged minutes after its check, is in the window; one scored after a pre-merge check isn't" "O '.q4 | .outcome == \"reverted\" and .quality_after == 40 and (.result | contains(\"came back in 1 of 1 run\"))'"
expect "a loop with no Quality lines is read on its checks and Good alone" "O '.q5 | .outcome == \"kept\" and (has(\"quality_before\") or has(\"quality_after\") | not)'"
exit $fail
