#!/usr/bin/env bash
# Checks fleet/retry.py from a made-up registry, launchd jobs and ledger: a run that hit its usage limit is retried after the
# reset and not before, a check that failed on content waits for a fix, and the guards (reruns.json's safe list, paused, slot, cap, next
# run, quiet moment) hold. launchctl is a stand-in that records each kickstart. Nothing real is read or started.
# Usage: tests/retry.test.sh   Needs bash, jq and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d); D=$AGENT_OPS_DIR
export HOME=$D  # runners must sit under home
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" "$D/LA" "$D/kit/bin" "$D/checks" "$D/loops/posts" "$D/loops/ads" "$D/loops/mail" "$D/fleet" && export PATH="$D/bin:$PATH"
cat > "$D/bin/launchctl" <<'S'
#!/bin/sh
case $1 in
  list) printf 'PID\tStatus\tLabel\n'; cat "$AGENT_OPS_DIR/loaded.txt" 2>/dev/null ;;
  kickstart) echo "$2" >> "$AGENT_OPS_DIR/kicked" ;;
esac
S
printf '#!/bin/sh\nexit 0\n' > "$D/bin/ps"
cat > "$D/kit/bin/ops-check" <<'S'
#!/bin/sh
[ "$1" = -l ] && shift 2; [ "$1" = -- ] && shift
"$@" >/dev/null; c=$?; echo "{\"loop\":\"fleet-retry\",\"date\":\"$FLEET_NOW\",\"check\":\"$([ $c = 0 ] && echo pass || echo fail)\"}" >> "$AGENT_OPS_DIR/runs.jsonl"
S
chmod +x "$D/bin/"* "$D/kit/bin/"*
echo "{\"launch_agents\": \"$D/LA\", \"kit\": \"$D/kit\", \"tasks\": \"$D/none\", \"registry\": \"$D/REGISTRY.md\"}" > "$D/fleet.json"
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }

cat > "$D/REGISTRY.md" <<'R'
## Registry

| Loop | Project | Runtime | Job | Schedule | Charter |
|---|---|---|---|---|---|
| posts | Shop | mac | com.t.posts | 10:00 | `loops/posts/POSTS.md` |
| ads | Shop | mac | com.t.ads | 09:30 | |
| mail | Shop | mac | com.t.mail | 08:00 | |
| boss | Shop | cloud | routine:boss | 06:00 | |
R
cat > "$D/reruns.json" <<'J'
{"posts": {"rerun": "safe", "why": "it skips a slot already posted"},
 "ads": {"rerun": "safe", "why": "no outward action"},
 "mail": {"rerun": "no", "why": "the email has no sent marker"},
 "boss": {"rerun": "safe", "why": "its report is per day"}}
J
printf '# Posts\nstatus: active\n' > "$D/loops/posts/POSTS.md"
for l in posts ads mail; do
  printf '#!/bin/sh\n' > "$D/loops/$l/run.sh"; touch -t 202611010000 "$D/loops/$l/run.sh"
  case $l in posts) h=10 m=0 ;; ads) h=9 m=30 ;; *) h=8 m=0 ;; esac
  python3 -c 'import plistlib, sys; open(sys.argv[1], "wb").write(plistlib.dumps({"Label": sys.argv[2], "ProgramArguments": ["/bin/sh", sys.argv[3]], "StartCalendarInterval": {"Hour": int(sys.argv[4]), "Minute": int(sys.argv[5])}}))' \
    "$D/LA/com.t.$l.plist" "com.t.$l" "$D/loops/$l/run.sh" $h $m
done
printf -- '-\t0\tcom.t.posts\n-\t0\tcom.t.ads\n-\t0\tcom.t.mail\n' > "$D/loaded.txt"
# 29 Nov: posts hit the usage limit at 10:40 (reset 11:00); ads finished but its check failed on content at 09:33; mail crashed
cat > "$D/runs.jsonl" <<'L'
{"loop":"posts","date":"2026-11-28T10:30:00","exit":0,"subtype":"success","is_error":false}
{"loop":"posts","date":"2026-11-28T10:30:05","check":"pass"}
{"loop":"posts","date":"2026-11-29T10:40:10","exit":1,"subtype":"success","is_error":true,"reason":"quota","resets_at":"2026-11-29T11:00:00"}
{"loop":"posts","date":"2026-11-29T10:40:10","check":"fail","detail":"no report; claude run crashed"}
{"loop":"ads","date":"2026-11-29T09:32:34","exit":0,"subtype":"success","is_error":false}
{"loop":"ads","date":"2026-11-29T09:33:15","check":"fail","detail":"the voice doesn't match the script"}
{"loop":"mail","date":"2026-11-29T08:20:00","exit":1,"subtype":"success","is_error":true,"reason":"crash"}
L
run() { FLEET_NOW=$1 python3 fleet/retry.py "${@:2}"; }
said() { run "$1" --dry-run | grep "^$2:"; }

expect "a quota failure waits for its reset" "said 2026-11-29T10:50:00 posts | grep -q 'wait, quota until 29 Nov 11:00'"
expect "and is retried once the reset has passed" "said 2026-11-29T11:05:00 posts | grep -q 'retry, quota, reset 11:00'"
expect "a run with no new limit waits for the latest reset any run logged" "echo '{\"loop\":\"other\",\"date\":\"2026-11-29T10:59:00\",\"exit\":1,\"is_error\":true,\"reason\":\"quota\",\"resets_at\":\"2026-11-29T16:00:00\"}' >> $D/runs.jsonl && said 2026-11-29T11:05:00 posts | grep -q 'wait, quota until 29 Nov 16:00'"
sed -i.bak '$d' "$D/runs.jsonl"
echo '{"loop":"other","date":"2026-11-29T10:59:00","exit":1,"is_error":true,"reason":"quota","resets_at":"never"}' >> "$D/runs.jsonl"; echo '{"loop":"fleet-retry","date":"2026-11-29T10:59:00","check":"pass","retried":{"x":1},"retry_of":"2026-11-29T10:00:00"}' >> "$D/runs.jsonl"; echo '{"loop":"ads","date":"2026-11-29T09:33:16","exit":1,"is_error":true,"reason":7}' >> "$D/runs.jsonl"
expect "a reset or a retry line it can't read is passed over, not a crash" "said 2026-11-29T11:05:00 posts | grep -q 'retry, quota'"
sed -i.bak '$d' "$D/runs.jsonl"; sed -i.bak '$d' "$D/runs.jsonl"; sed -i.bak '$d' "$D/runs.jsonl"
expect "a content failure waits for a fix" "said 2026-11-29T11:05:00 ads | grep -q 'wait, a fix'"
touch -t 202611291055 "$D/loops/ads/heard.py"
expect "a code file beside the runner changed after the failure is the fix, and the loop is retried" "said 2026-11-29T11:05:00 ads | grep -q 'retry, content, fixed 29 Nov 10:55'"
touch -t 202611290900 "$D/loops/ads/heard.py"; touch -t 202611291058 "$D/loops/ads/notes.md"
expect "a change before the failure, or to a file that isn't code, is no fix" "said 2026-11-29T11:05:00 ads | grep -q 'wait, a fix'"
printf 'print(1)\n' > "$D/checks/ads.py"; touch -t 202611291100 "$D/checks/ads.py"
expect "a change to the loop's check is a fix" "said 2026-11-29T11:05:00 ads | grep -q 'retry, content, fixed 29 Nov 11:00'"
echo '{"loop":"posts","date":"2026-11-29T10:41:00","exit":1,"subtype":"error_max_turns","is_error":true}' >> "$D/runs.jsonl"
expect "a run stopped by its turn or budget cap waits for a fix" "said 2026-11-29T11:05:00 posts | grep -q 'wait, a fix'"
sed -i.bak '$d' "$D/runs.jsonl"
expect "a loop not marked safe is never retried" "! run 2026-11-29T11:05:00 --dry-run | grep -q '^mail:'"
mv "$D/reruns.json" "$D/reruns.off"
expect "with no reruns.json nothing is retried" "[ -z \"\$(run 2026-11-29T11:05:00 --dry-run)\" ]"
mv "$D/reruns.off" "$D/reruns.json"
expect "a run whose next scheduled run comes first is left to it" "said 2026-11-30T09:10:00 posts | grep -q 'skip, its next run at 30 Nov 10:00 comes first'"
expect "a run whose slot a scheduled run has passed is left alone" "said 2026-11-30T10:30:00 posts | grep -q 'skip, a scheduled run came since'"

printf -- '-\t0\tcom.t.posts\n77\t0\tcom.t.ads\n-\t0\tcom.t.mail\n' > "$D/loaded.txt"
expect "nothing is retried while a fleet job runs" "said 2026-11-29T11:05:00 posts | grep -q 'wait, a quiet moment'"
printf -- '-\t0\tcom.t.ads\n-\t0\tcom.t.mail\n' > "$D/loaded.txt"
expect "a loop whose job isn't loaded is paused" "said 2026-11-29T11:05:00 posts | grep -q 'skip, paused'"
printf -- '-\t0\tcom.t.posts\n-\t0\tcom.t.ads\n-\t0\tcom.t.mail\n' > "$D/loaded.txt"
printf '# Posts\nstatus: paused\n' > "$D/loops/posts/POSTS.md"
expect "a loop whose charter isn't active is paused" "said 2026-11-29T11:05:00 posts | grep -q 'skip, paused'"
printf '# Posts\nstatus: active\n' > "$D/loops/posts/POSTS.md"

expect "--check fails while a retry is overdue" "! run 2026-11-29T12:30:00 --check >/dev/null"
expect "a dry run changes nothing" "[ ! -e $D/kicked ] && ! grep -q fleet-retry $D/runs.jsonl"
run 2026-11-29T11:05:00 >/dev/null
expect "a tick reruns one loop, the oldest failure, with launchctl kickstart" "[ \"\$(cat $D/kicked)\" = gui/\$(id -u)/com.t.ads ]"
expect "and logs it as a fleet-retry check line naming the run it retries" "grep '\"retried\": \"ads\"' $D/runs.jsonl | jq -e '.loop == \"fleet-retry\" and .check == \"pass\" and .retry_of == \"2026-11-29T09:33:15\" and .reason == \"content\"' >/dev/null"
expect "the first tick of the day also logs its own check" "[ \$(grep -c '\"loop\":\"fleet-retry\",\"date\":\"2026-11-29T11:05:00\",\"check\":\"pass\"' $D/runs.jsonl) = 1 ]"
run 2026-11-29T11:35:00 >/dev/null; run 2026-11-29T12:05:00 >/dev/null
expect "ticks while the retry runs don't rerun it, and the next loop gets its turn" "[ \"\$(sort $D/kicked | uniq -c | awk '{print \$1}' | sort -u)\" = 1 ] && grep -q com.t.posts $D/kicked"
expect "the daily check is logged once a day" "[ \$(grep -c '\"loop\":\"fleet-retry\",\"date\":\"[^\"]*\",\"check\"' $D/runs.jsonl) = 1 ]"
expect "--check passes while retries run, even with another loop waiting its turn" "run 2026-11-29T11:50:00 --check >/dev/null"
expect "--check passes once every due retry is done, even one done within the hour" "run 2026-11-29T12:10:00 --check >/dev/null && run 2026-11-29T13:10:00 --check >/dev/null"
# the retry of ads fails again on content, a second fix lands, and so on: two retries a slot at most
echo '{"loop":"ads","date":"2026-11-29T12:10:00","check":"fail","detail":"still wrong"}' >> "$D/runs.jsonl"; touch -t 202611291215 "$D/loops/ads/heard.py"
expect "a retry that fails again is retried once its own fix lands" "said 2026-11-29T12:20:00 ads | grep -q 'retry, content'"
run 2026-11-29T12:20:00 >/dev/null
echo '{"loop":"ads","date":"2026-11-29T12:40:00","check":"fail","detail":"still wrong"}' >> "$D/runs.jsonl"; touch -t 202611291245 "$D/loops/ads/heard.py"
expect "and a slot gets two retries at most" "said 2026-11-29T12:50:00 ads | grep -q 'skip, 2 retries this slot'"

echo "{\"at\": \"2026-11-29T07:25:00+01:00\", \"routines\": [{\"id\": \"trig_1\", \"name\": \"boss\", \"enabled\": true, \"next_run_at\": \"2099-01-01T05:00:00Z\", \"last_status\": \"failed\", \"last_finished_at\": \"2026-11-29T05:10:00Z\"}]}" > "$D/fleet/cloud.json"
expect "a failed cloud routine marked safe gets one queue line saying how to rerun it" "run 2026-11-29T08:00:00 --routines | grep -q '| retry | rerun routine boss (trig_1).* | chief | run it once now with RemoteTrigger (action run, id trig_1)'"
echo '{"routines": [{"name": "boss", "enabled": true, "last_status": "failed"}]}' > "$D/fleet/cloud.json"
expect "a routine with no id in the snapshot is passed over" "[ -z \"\$(run 2026-11-29T08:00:00 --routines)\" ]"
for bad in '' 'not json' '[]' '{"routines": null}' '{"routines": "x"}' '{"routines": [1, {"id": "t"}]}' '{"routines": [{"name": "boss", "id": "t", "enabled": true, "last_status": "failed", "next_run_at": "junk"}]}' '{"routines": [{"name": "boss", "id": "t", "enabled": true, "last_status": "failed", "next_run_at": "2026-11-29T09:00:00"}]}'; do
  printf '%s' "$bad" > "$D/fleet/cloud.json"; run 2026-11-29T08:00:00 --routines >/dev/null 2>&1 || echo "$bad" >> "$D/crashed"
done
expect "a snapshot of any shape never crashes --routines" "[ ! -e $D/crashed ]"
sed -i.bak 's/"boss": {"rerun": "safe"/"boss": {"rerun": "no"/' "$D/reruns.json"
expect "and none when it isn't marked safe" "[ -z \"\$(run 2026-11-29T08:00:00 --routines)\" ]"
exit $fail
