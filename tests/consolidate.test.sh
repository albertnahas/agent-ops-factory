#!/usr/bin/env bash
# Checks consolidate/check.py: a move into a linked archive passes; a lost line, a changed mission block, an unlinked
# or missing archive fails. Usage: tests/consolidate.test.sh   Needs bash and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
expect() { if eval "$2" >/dev/null; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
check() { python3 consolidate/check.py "$@"; }
printf '# Ops\n\n<!-- mission -->\nKeep it up.\n<!-- /mission -->\n\n## Rules\n\n- Grade every PR.\n\n## History\n\n- 2026-09-01: the outage.\n- 2026-09-02: decided to grade every PR.\n' > "$T/before.md"
printf '# Ops\n\n<!-- mission -->\nKeep it up.\n<!-- /mission -->\n\n## Rules\n\n- Grade every PR.\n\nHistory: [OPS.archive.md](./OPS.archive.md)\n' > "$T/after.md"
printf '# Ops archive\n\n## Moved 2026-11-27 from "History"\n\n## History\n\n- 2026-09-01: the outage.\n- 2026-09-02: decided to grade every PR.\n' > "$T/OPS.archive.md"
expect "a move into a linked archive passes" "check $T/before.md $T/after.md $T/OPS.archive.md"
grep -v outage "$T/OPS.archive.md" > "$T/lossy.md"; cp "$T/after.md" "$T/after-lossy.md"; sed -i.bak 's/OPS.archive.md/lossy.md/g' "$T/after-lossy.md"
expect "a line in neither the file nor the archive fails, and says which" "{ check $T/before.md $T/after-lossy.md $T/lossy.md || true; } | grep -q 'the first: - 2026-09-01: the outage' && ! check $T/before.md $T/after-lossy.md $T/lossy.md"
sed 's/Keep it up./Keep it up, mostly./' "$T/after.md" > "$T/after-mission.md"; printf -- '- Keep it up.\n' >> "$T/after-mission.md"
expect "a changed mission block fails, even with its words kept" "! check $T/before.md $T/after-mission.md $T/OPS.archive.md"
grep -v archive "$T/after.md" > "$T/after-unlinked.md"
expect "an archive the file doesn't link fails" "! check $T/before.md $T/after-unlinked.md $T/OPS.archive.md"
expect "a missing archive fails" "! check $T/before.md $T/after.md $T/gone.md"
cp "$T/OPS.archive.md" "$T/old-archive.md"; printf '\n## Moved 2026-12-01 from "Rules"\n' >> "$T/OPS.archive.md"
expect "an archive that only grew passes against its old copy" "check $T/old-archive.md $T/OPS.archive.md"
expect "an archive that shrank fails against its old copy" "! check $T/OPS.archive.md $T/old-archive.md"
printf '# Ops\n\n- Grade every PR.\n- Grade every PR.\n  - nested rule\n' > "$T/dup.md"; printf '# Ops\n\n- Grade every PR.\n- nested rule\n[a](a.md)\n' > "$T/dup-after.md"; : > "$T/a.md"
expect "a dropped duplicate or a changed indent is a lost line" "{ check $T/dup.md $T/dup-after.md $T/a.md || true; } | grep -q '^2 lines are gone'"
expect "a missing or empty BEFORE proves nothing" "! check $T/gone.md $T/after.md && : > $T/empty.md && ! check $T/empty.md $T/after.md"
sed 's|(./OPS.archive.md)|OPS.archive.md is somewhere|' "$T/after.md" > "$T/after-named.md"
expect "naming the archive without linking it fails" "! check $T/before.md $T/after-named.md $T/OPS.archive.md"
sed 's|(./OPS.archive.md)|(https://example.com/OPS.archive.md)|' "$T/after.md" > "$T/after-away.md"
expect "a link to the archive's name on another site isn't a link to it" "! check $T/before.md $T/after-away.md $T/OPS.archive.md"
expect "the pass says how many lines moved" "check $T/before.md $T/after.md $T/OPS.archive.md | grep -q ', 3 moved out,'"

# Meaning pass trigger: one folder a week, the least recently reviewed of those with enough memories, dated from the done log
O="$T/ops"; mkdir -p "$O"/mem/{big,small,old,gone}
for i in 1 2 3; do : > "$O/mem/big/m$i.md"; : > "$O/mem/old/m$i.md"; : > "$O/mem/gone/m$i.md"; done
: > "$O/mem/big/m4.md"; : > "$O/mem/small/m1.md"; : > "$O/mem/big/archive.md"; : > "$O/mem/big/topic-x.md"
for d in big small old gone; do : > "$O/mem/$d/MEMORY.md"; done
printf '# Queue\ndate | kind | item | owner | next | done when | source\n' > "$O/QUEUE.md"
printf '# Done\ndate | kind | item | outcome\n2026-11-01 | meaning | %s/mem/old | done: moved 2\n2026-11-20 | meaning | %s/mem/big | skipped\n' "$O" "$O" > "$O/DONE.md"
echo "{\"home\": \"$O\", \"memory\": [\"$O/mem/*/MEMORY.md\"], \"waiting\": {\"queue\": {\"path\": \"$O/QUEUE.md\"}}, \"meaning\": {\"min\": 3, \"skip\": [\"$O/mem/gone\"]}}" > "$O/fleet.json"
meaning() { FLEET_NOW="$1" FLEET_CONFIG="$O/fleet.json" python3 consolidate/meaning.py --json ${2:-} > "$O/said"; }
meaning 2026-12-01T10:00
expect "meaning: counts memories, not the index, archive or topic files; skips the skip list and folders under min" "jq -e '([.folders[] | {(.path | split(\"/\") | last): .memories}] | add) == {big: 4, small: 1, old: 3}' $O/said"
expect "meaning: a never-reviewed folder is due before one reviewed, and an outcome not 'done' isn't a review" "jq -e '.due.path | endswith(\"/mem/big\")' $O/said"
expect "meaning: a dry run writes no state" "[ ! -e $O/meaning.json ]"
printf '2026-11-28 | meaning | %s/mem/big/ (4 memories) | done: nothing lost\n' "$O" >> "$O/DONE.md"
meaning 2026-12-01T10:00 --record
expect "meaning: --record keeps the done dates, and nothing is due within 7 days of a pass" "jq -e '.due == null and .recorded' $O/said && jq -e '.[\"$O/mem/big\"] == \"2026-11-28\"' $O/meaning.json"
meaning 2026-12-04T23:00
expect "meaning: after a week the folder reviewed longest ago is due" "jq -e '.due == null' $O/said && meaning 2026-12-05T00:00 && jq -e '.due.path | endswith(\"/mem/old\")' $O/said"
printf '2026-12-05 | meaning | %s/mem/old | dropped: over cap\n' "$O" >> "$O/DONE.md"; meaning 2026-12-06T10:00
expect "meaning: a line closed some other way rests the trigger a week, and the folder comes back after it" "jq -e '.due == null' $O/said && meaning 2026-12-12T10:00 && jq -e '.due.path | endswith(\"/mem/old\")' $O/said"
printf '# Done\ndate | kind | item | outcome\n' > "$O/DONE.md"; meaning 2026-12-06T10:00
expect "meaning: the state keeps a date the done log has lost, and a done line names the folder with ~ or in full" "jq -e '.folders[] | select(.path | endswith(\"/mem/big\")) | .reviewed == \"2026-11-28\"' $O/said"
mkdir -p "$HOME/.meaning-test.$$" && trap 'rm -rf "$T" "$HOME/.meaning-test.$$"' EXIT; H="$HOME/.meaning-test.$$"; for i in 1 2 3; do : > "$H/m$i.md"; done; : > "$H/MEMORY.md"
printf '# Done\ndate | kind | item | outcome\n2026-12-01 | meaning | ~/.meaning-test.%s | done: x\n' $$ > "$O/DONE.md"; rm -f "$O/meaning.json"
echo "{\"home\": \"$O\", \"memory\": [\"$H/MEMORY.md\"], \"waiting\": {\"queue\": {\"path\": \"$O/QUEUE.md\"}}, \"meaning\": {\"min\": 3}}" > "$O/fleet.json"
meaning 2026-12-02T10:00
expect "meaning: a folder under home is shown with ~ and matched from a ~ done line" "jq -e '.folders[0].path == \"~/.meaning-test.$$\" and .folders[0].reviewed == \"2026-12-01\"' $O/said"
[ "$fail" -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
