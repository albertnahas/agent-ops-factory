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

# Fold pass: the file grown most since its last fold is due; its check judges the fold against git, not the run's copy
R="$T/repo"; mkdir -p "$R"; git -C "$R" init -q; git -C "$R" config user.email t@t; git -C "$R" config user.name t
printf '# Rules\n\n<!-- mission -->\nKeep it up.\n<!-- /mission -->\n\n| Loop | Job |\n|---|---|\n| a | b |\n\n- After the 1 Dec outage, retry the deploy once.\n- After the 3 Dec outage, retry the build once.\n- After the 5 Dec outage, retry the upload once.\n' > "$R/RULES.md"
printf 'x\n' > "$R/OTHER.md"; git -C "$R" add -A; git -C "$R" commit -qm base; BASE=$(git -C "$R" rev-parse HEAD)
echo "{\"home\": \"$O\", \"fold\": {\"files\": [\"$R/RULES.md\", \"$R/OTHER.md\", \"$R/GONE.md\"]}}" > "$O/fleet.json"
fold() { FLEET_NOW="${NOW:-2026-12-13T10:00}" FLEET_CONFIG="$O/fleet.json" python3 consolidate/fold.py "$@"; }
fold --json > "$O/said"
expect "fold: the file grown most is due, a missing file never" "jq -e '.due.path | endswith(\"/RULES.md\")' $O/said"
fold --record "$R/RULES.md" "$(wc -c < "$R/RULES.md")"; fold --json > "$O/said"
expect "fold: a file folded within 7 days rests, so the next one grown is due" "jq -e '.due.path | endswith(\"/OTHER.md\")' $O/said"
fold --record "$R/OTHER.md" 2; NOW=2026-12-25T10:00 fold --json > "$O/said"
expect "fold: a file that hasn't grown since its fold isn't due" "jq -e '.due == null' $O/said"
D=$(date +%F); REP="$O/report.md"; NOW=${D}T10:00
printf -- "- Retry a failed deploy, build or upload step once before reporting it (folded $D).\n" > "$O/principle"
printf '# Rules\n\n<!-- mission -->\nKeep it up.\n<!-- /mission -->\n\n| Loop | Job |\n|---|---|\n| a | b |\n\n' > "$R/RULES.md"; cat "$O/principle" >> "$R/RULES.md"
printf 'Folded patches: [RULES.archive.md](RULES.archive.md)\n' >> "$R/RULES.md"
printf "# Archive\n\n## Folded $D into \"retry once\"\n\nThree incident patches of one rule.\n\n- After the 1 Dec outage, retry the deploy once.\n- After the 3 Dec outage, retry the build once.\n- After the 5 Dec outage, retry the upload once.\n" > "$R/RULES.archive.md"
printf 'RULES.md: 3 patches into one principle.\nReviewer: no behaviour lost.\n' > "$REP"
expect "fold: patches moved to the archive under one principle, smaller file, reviewer line, passes" "fold check $R/RULES.md $BASE $REP | grep -q '^good: '"
grep -v Reviewer "$REP" > "$O/r2"; expect "fold: no reviewer line fails" "! fold check $R/RULES.md $BASE $O/r2"
sed -i.bak "s/^## Folded $D/## Moved $D/" "$R/RULES.archive.md"; expect "fold: no Folded heading for today fails" "{ fold check $R/RULES.md $BASE $REP || true; } | grep -q 'no .## Folded'"
sed -i.bak "s/^## Moved $D/## Folded $D/" "$R/RULES.archive.md"
cp "$R/RULES.md" "$O/keep"; sed -i.bak 's/| a | b |/| a | c |/' "$R/RULES.md"
expect "fold: a changed table line fails" "{ fold check $R/RULES.md $BASE $REP || true; } | grep -q 'table lines changed'"; cp "$O/keep" "$R/RULES.md"
sed -i.bak '/retry the upload/d' "$R/RULES.archive.md"
expect "fold: a patch dropped instead of moved fails" "! fold check $R/RULES.md $BASE $REP"
git -C "$R" checkout -q -- RULES.md; rm "$R/RULES.archive.md"; printf 'RULES.md\nNothing folded: each rule stands alone.\n' > "$REP"
expect "fold: an unchanged file passes only with Nothing folded: and why" "fold check $R/RULES.md $BASE $REP && printf 'RULES.md\n' > $REP && ! fold check $R/RULES.md $BASE $REP"
printf '\n- one more rule\n' >> "$R/RULES.md"; printf 'RULES.md\nReviewer: ok\n' > "$REP"
expect "fold: a file that grew fails" "{ fold check $R/RULES.md $BASE $REP || true; } | grep -q 'grew'"
git -C "$R" checkout -q -- RULES.md; printf 'old\n' > "$R/RULES.archive.md"; git -C "$R" add RULES.archive.md; git -C "$R" commit -qm arch; BASE2=$(git -C "$R" rev-parse HEAD)
printf 'new\n' > "$R/RULES.archive.md"; printf 'RULES.md\nNothing folded: none.\n' > "$REP"
expect "fold: an unchanged file with a changed archive fails" "{ fold check $R/RULES.md $BASE2 $REP || true; } | grep -q 'archive.md changed'"
git -C "$R" checkout -q -- RULES.archive.md

# The runner, with claude-run, ops-check and gh stubbed: a symlinked path and a subfolder file, an existing branch left alone
B="$T/origin.git"; git init -q --bare "$B"; W="$T/real/work"; mkdir -p "$W/docs" "$T/real"; git -C "$W" init -q -b main; git -C "$W" config user.email t@t; git -C "$W" config user.name t
printf -- '- a rule\n' > "$W/docs/LOOP.md"; git -C "$W" add -A; git -C "$W" commit -qm base; git -C "$W" remote add origin "$B"; git -C "$W" push -q origin main; git -C "$W" remote set-head origin main
ln -s "$T/real" "$T/link"; mkdir -p "$T/ops/bin"
printf '#!/bin/bash\nr=$(sed -E "s/.*report to ([^ ]+)\\. .*/\\1/" <<<"$2"); printf "LOOP.md\\nNothing folded: one rule.\\n" > "$r"\n' > "$T/ops/bin/claude-run"
printf '#!/bin/bash\n[ "$1" = -l ] && shift 2; shift; "$@"\n' > "$T/ops/bin/ops-check"; chmod +x "$T/ops/bin/"*
echo "{\"home\": \"$T/ops\", \"fold\": {\"files\": [\"$T/link/work/docs/LOOP.md\"]}}" > "$O/fleet.json"
printf 'import os, sys\nos.execvp(sys.executable, [sys.executable, "%s/consolidate/fold.py", "check", *sys.argv[1:]])\n' "$PWD" > "$T/ops/check.py"
run() { AGENT_OPS_DIR="$T/ops" FLEET_CONFIG="$O/fleet.json" FOLD_CHECK="$T/ops/check.py" FOLD_SAVE=true bash consolidate/fold.sh >/dev/null 2>&1; }
expect "fold.sh: a symlinked subfolder file with nothing to fold passes and is recorded" "run && jq -e 'keys[0] | endswith(\"/link/work/docs/LOOP.md\")' $T/ops/fold.json"
git -C "$W" branch -q "fold/$D-docs-loop"; rm "$T/ops/fold.json"
expect "fold.sh: an existing branch fails the run and is left alone" "! run && git -C $W rev-parse -q --verify fold/$D-docs-loop"
[ "$fail" -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
