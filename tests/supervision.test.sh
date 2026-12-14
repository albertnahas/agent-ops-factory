#!/usr/bin/env bash
# Checks fleet/due.py and fleet/supervision.py from a made-up registry, charters, Orders, ledger and review reports. Nothing
# real is read.
# Usage: tests/supervision.test.sh   Needs bash and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-11-25T12:00:00
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/docs/orders" "$D/rev" "$D/docs/imp"
echo "{\"launch_agents\": \"$D/none\", \"tasks\": \"$D/none\"}" > "$D/fleet.json"
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
cat > "$D/REGISTRY.md" <<'R'
## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor |
|---|---|---|---|---|---|---|---|---|
| boss | Shop | cloud | routine:boss | daily | | | you | |
| posts | Shop | mac | com.t.posts | daily | `docs/posts.md` | | boss | boss |
| ads | Shop | mac | com.t.ads | weekly | `docs/ads.md` | | boss | boss |
| fixes | Shop | cloud | routine:fixes | on demand | | | boss | routine:boss |
| improver | Shop | mac | com.t.improver | daily | `docs/IMPROVER.md` | | you | |
| other | Shop | mac | com.t.other | daily | | | you | |
R
for l in posts ads; do
  printf '# %s\n\nOrders: [orders/%s.md](./orders/%s.md)\n\n<!-- mission -->\n- **Floor:** at least 10\n<!-- /mission -->\n\n## Daily report\n\nWrite `reports/%s/YYYY-MM-DD.md`.\n' $l $l $l $l > "$D/docs/$l.md"
  mkdir -p "$D/docs/reports/$l"
done
printf '# Improver\n\n## Report\n\n`imp/YYYY-MM-DD.md`\n' > "$D/docs/IMPROVER.md"
cat > "$D/docs/orders/posts.md" <<'O'
# Orders: posts

| Order | Moves | Stop rule | Read date |
|---|---|---|---|
| **E1** reels | views | none | judge 2026-12-01, result 2027-01-10 |
| **E2** carousels | saves | none | 2026-12-12 |

**Target:** at least 12 a day

Next check: 2026-12-01

## Changes

date | why | by
O
cat > "$D/docs/orders/ads.md" <<'O'
# Orders: ads

| Order | Moves | Stop rule | Read date |
|---|---|---|---|

- **Next check:** 2026-12-08
O
printf '%s\n' '{"loop":"posts","date":"2026-11-22T20:00:00","check":"pass","value":15,"better":"higher"}' '{"loop":"posts","date":"2026-11-23T07:00:00","check":"pass","value":14,"better":"higher"}' \
  '{"loop":"ads","date":"2026-11-18T09:00:00","check":"pass","value":11,"better":"higher"}' 'not json' > "$D/runs.jsonl"
S() { python3 fleet/supervision.py boss "$1" > "$D/said" 2>&1; }
U() { python3 fleet/due.py boss "$1" > "$D/due" 2>&1; }
cat > "$D/rev/2026-11-23.md" <<'M'
5. **Actions taken**
   - **posts**: kept · read through 2026-11-22 · its E1 order reads on 12-01
   - `ads`: **changed** in #40 · read through 2026-11-18
   - fixes: Kept · read through 2026-11-16 · next check 2026-12-02, no fix PRs this week
M
cp "$D/rev/2026-11-23.md" "$D/2026-11-23.md"

# coverage, as before
expect "every supervised loop, one named by its job and one in bold, passes" "S $D/2026-11-23.md && grep -q 'reviewed all 3: posts, ads, fixes' $D/said"
expect "a folder reads its newest report" "S $D/rev && grep -q 'reviewed all 3' $D/said"
sed '/fixes/d' "$D/2026-11-23.md" > "$D/b-2026-11-23.md"
expect "a supervised loop with no line fails" "! S $D/b-2026-11-23.md && grep -q 'fixes: no' $D/said"
sed 's/read through 2026-11-22/read through 2026-11-20/' "$D/2026-11-23.md" > "$D/c-2026-11-23.md"
expect "reading through less than the loop's last run fails" "! S $D/c-2026-11-23.md && grep -q 'posts: read through 2026-11-20, but it ran on 2026-11-22' $D/said"
cp "$D/runs.jsonl" "$D/runs.keep"
printf '%s\n' '{"loop":"posts","date":"2026-11-20T08:00:00","cost":0.5}' >> "$D/runs.jsonl"
expect "a model loop's idle check lines after its last run aren't runs to read" "S $D/c-2026-11-23.md"
printf '%s\n' '{"loop":"posts","date":"2026-11-22T08:00:00","cost":0.5}' >> "$D/runs.jsonl"
expect "a model loop's later run still must be read" "! S $D/c-2026-11-23.md && grep -q 'posts: read through 2026-11-20, but it ran on 2026-11-22' $D/said"
mv "$D/runs.keep" "$D/runs.jsonl"
echo '4. **Supervision:** posts, ads and fixes Orders kept.' > "$D/d-2026-11-23.md"
expect "one sentence for every loop fails, naming each" "! S $D/d-2026-11-23.md && [ \$(grep -c ': no ' $D/said) -eq 3 ]"
cp "$D/2026-11-23.md" "$D/report.md"
expect "a report with no date in its name fails" "! S $D/report.md && grep -q 'no report named' $D/said"
expect "a supervisor no row names fails" "! python3 fleet/supervision.py nobody-here $D/2026-11-23.md > $D/said && grep -q 'no registry row names nobody-here' $D/said"
sed 's/read through 2026-11-18/read through 9999-99-99/' "$D/2026-11-23.md" > "$D/e-2026-11-23.md"
expect "a read-through that's no date fails" "! S $D/e-2026-11-23.md && grep -q 'ads: read through 9999-99-99, which is no date' $D/said"
sed 's/read through 2026-11-18/read through 2026-11-30/' "$D/2026-11-23.md" > "$D/f-2026-11-23.md"
expect "a read-through after the review fails" "! S $D/f-2026-11-23.md && grep -q 'ads: read through 2026-11-30' $D/said"
{ cat "$D/2026-11-23.md"; echo '   - ads: retired · read through 2026-11-18'; } > "$D/g-2026-11-23.md"
expect "a loop on two lines fails" "! S $D/g-2026-11-23.md && grep -q 'ads: named on more than one line' $D/said"

# checkpoints
expect "nothing is due before the first checkpoint" "U $D/2026-11-23.md && grep -q 'nothing due on 2026-11-25 for 3 loops' $D/due"
export FLEET_NOW=2026-12-01T09:00:00
expect "on its day, an Order's first read date and the Next check are due, and the Target met says so" \
  "U $D/2026-11-23.md && [ \"\$(grep '^posts' $D/due)\" = \"\$(printf '%s\n' \"posts: Order 'E1 reels' reaches its read date 2026-12-01\" 'posts: next check 2026-12-01' 'posts: Target met (at least 12 a day): decide its raise')\" ]"
expect "a checkpoint on its own day is no gap yet" "S $D/2026-11-23.md"
export FLEET_NOW=2026-12-02T09:00:00
expect "a checkpoint left in place past its day fails, until the supervisor moves it" "! S $D/2026-11-23.md && grep -q 'posts: next check 2026-12-01' $D/said && grep -q \"posts: Order 'E1 reels'\" $D/said"
sed -i.bak 's/judge 2026-12-01, result 2027-01-10/result 2027-01-10/; s/Next check: 2026-12-01/Next check: 2026-12-12/' "$D/docs/orders/posts.md"
expect "moved checkpoints clear it; a review line's next check counts for a loop with no Orders" "S $D/2026-11-23.md && U $D/2026-11-23.md && [ \"\$(cat $D/due)\" = 'fixes: next check 2026-12-02' ]"
export FLEET_NOW=2026-12-03T09:00:00
expect "and fails once left past its day" "! S $D/2026-11-23.md && grep -q 'fixes: next check 2026-12-02' $D/said"
sed 's/next check 2026-12-02/next check 2026-12-09/; s/read through 2026-11-22/read through 2026-11-23/' "$D/2026-11-23.md" > "$D/2026-12-02.md"
expect "and the newer review's next check clears that" "S $D/2026-12-02.md"
sed 's/ · next check 2026-12-09//' "$D/2026-12-02.md" > "$D/h-2026-12-02.md"
expect "a reviewed loop with no Next check fails" "! S $D/h-2026-12-02.md && grep -q 'fixes: no Next check' $D/said"
sed 's/\*\*posts\*\*: kept/**posts**: kept · reviewed 2026-11-23/; s/fixes: Kept/fixes: Kept · reviewed 2026-11-16/' "$D/2026-12-02.md" > "$D/i-2026-12-02.md"
expect "a carried line keeps its reviewed date, and reads through to it" "S $D/i-2026-12-02.md"
sed 's/fixes: Kept/fixes: Kept · reviewed 2026-12-05/' "$D/2026-12-02.md" > "$D/j-2026-12-02.md"
expect "a reviewed date after the report fails" "! S $D/j-2026-12-02.md && grep -q 'fixes: reviewed 2026-12-05' $D/said"

# events since the last review
echo '{"loop":"ads","date":"2026-11-29T09:00:00","check":"pass","value":4,"better":"higher"}' >> "$D/runs.jsonl"
expect "below its Floor since after its review is due, and a gap from the next day" \
  "U $D/2026-11-23.md && grep -q 'ads: below its Floor since 2026-11-29 (4 against 10)' $D/due && ! S $D/2026-11-23.md && grep -q 'ads: below its Floor since' $D/said"
expect "a later review must read through that run" "! S $D/2026-12-02.md && grep -q 'ads: read through 2026-11-18, but it ran on 2026-11-29' $D/said"
sed 's/read through 2026-11-18/read through 2026-11-29/' "$D/2026-12-02.md" > "$D/rev/2026-12-02.md"
expect "a review after it went below clears it" "U $D/rev && ! grep -q 'ads' $D/due"
mkdir -p "$D/sameday" && cp "$D/rev/2026-12-02.md" "$D/sameday/2026-11-29.md"
expect "a Floor breach dated the day of the review is still due" "U $D/sameday && grep -q 'ads: below its Floor since 2026-11-29' $D/due"
printf '# 2026-12-01\n\n## Escalations\n\n1. ad budget question, first raised 2026-10-03\n\n## Orders requests\n\n- end E2 early: its stop rule fired\n' > "$D/docs/reports/posts/2026-12-01.md"
expect "an Orders request after its last review is due" "U $D/2026-11-23.md && grep -q 'posts: 1 Orders request(s) in its 2026-12-01 report' $D/due"
expect "one the supervisor reviewed after isn't, nor are escalations carried forward" "U $D/rev && ! grep -q 'posts' $D/due"
mkdir -p "$D/same" && cp "$D/rev/2026-12-02.md" "$D/same/2026-12-01.md"
expect "an Orders request dated the day of the review is still due" "U $D/same && grep -q 'posts: 1 Orders request(s) in its 2026-12-01 report' $D/due"
printf '# 2026-12-01\n\n## Orders requests\n\n- None this run.\n' > "$D/docs/reports/ads/2026-12-01.md"
expect "an Orders requests list that says none asks nothing" "U $D/2026-11-23.md && ! grep -q 'ads: .*Orders request' $D/due"
printf '# Improver 2026-12-03\n\n## Notes sent\n\n- ads: listings never pay off, a strategy call\n- fixes-two: unlike posts, it never ships\n' > "$D/docs/imp/2026-12-03.md"
expect "an improver note about a loop after its last review is due" "U $D/rev && [ \"\$(cat $D/due)\" = 'ads: an improver note in its 2026-12-03 report' ]"
mkdir -p "$D/impsame" && cp "$D/rev/2026-12-02.md" "$D/impsame/2026-12-03.md"
expect "an improver note dated the day of the review is still due" "U $D/impsame && grep -q 'ads: an improver note in its 2026-12-03 report' $D/due"
expect "due.py lists a loop with no line as never reviewed" "U $D/b-2026-11-23.md && grep -q 'fixes: never reviewed' $D/due"

# Floor raises: each on its parent's due list, the chief's for a loop whose Parent is you, and never a review owed
cat > "$D/REGISTRY.md" <<'R'
## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Parent | Role |
|---|---|---|---|---|---|---|---|---|
| boss | Shop | cloud | routine:boss | daily | | | you | chief |
| posts | Shop | mac | com.t.posts | daily | `docs/posts.md` | | boss | |
| other | Shop | mac | com.t.other | daily | `docs/other.md` | | you | |
R
printf '# other\n\n<!-- mission -->\n- **Floor:** at least 10\n<!-- /mission -->\n' > "$D/docs/other.md"
for d in 2026-11-12 2026-11-26 2026-12-02; do printf '{"loop":"posts","date":"%sT09:00:00","check":"pass","value":20,"better":"higher"}\n' $d; done >> "$D/runs.jsonl"
for d in 2026-11-12 2026-11-19 2026-11-26 2026-12-02; do printf '{"loop":"other","date":"%sT09:00:00","check":"pass","value":30,"better":"higher"}\n' $d; done >> "$D/runs.jsonl"
mkdir -p "$D/rev2" && { cat "$D/rev/2026-12-02.md"; echo '   - other: kept · read through 2026-12-02 · next check 2026-12-10'; } > "$D/rev2/2026-12-02.md"
expect "a Floor raise waits for the loop's next check, so moving the check declines it" "U $D/rev2 && ! grep -q 'Floor held' $D/due"
export FLEET_NOW=2026-12-12T09:00:00
expect "at its next check a Floor held 4 weeks is its parent's to raise, its worst reading each week; the chief gets one whose Parent is you" \
  "U $D/rev2 && [ \"\$(grep 'Floor held' $D/due)\" = \"\$(printf '%s\n' 'posts: Floor held 4 weeks (20, 15, 14, 20): raise it to 14 or say why not (passes the Target at least 12 a day: raise the Target first)' 'other: Floor held 4 weeks (30, 30, 30, 30): raise it to 30 or say why not')\" ]"
expect "a Floor raise is never a gap in the supervisor's coverage" "S $D/rev2; ! grep -q 'Floor held' $D/said && ! grep -q '^other' $D/said"

[ "$fail" -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
