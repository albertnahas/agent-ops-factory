#!/bin/bash
# Fold pass runner (consolidate/CONSOLIDATE.md, "Fold pass"): one rule file a run, the one fold.py says grew most since
# its last fold. The model edits a worktree of the file's repo on a fresh branch, never your checkout, so nothing half
# folded is ever committed by another loop. A passing check opens a PR; one the run's fresh reviewer graded A is
# squash-merged, unless the file's `merge` is false, where the repo's own PR sweep grades and merges it.
# Env: AGENT_OPS_DIR (default ~/.agent-ops), FLEET_CONFIG, FOLD_CHECK (default $AGENT_OPS_DIR/checks/$OPS_LOOP.py, which
# runs `fold.py check "$@"`), FOLD_SAVE (commits the report and fold.json in home: FOLD_SAVE "<message>" <path>...; default
# plain git), FOLD_BUDGET (USD, default 5). Needs git, gh, jq and the kit's claude-run and ops-check in AGENT_OPS_DIR/bin.
{  # read it all before running, so a pull mid-run can't splice in new lines
set -uo pipefail
F=$(cd "$(dirname "$0")" && pwd); OPS=${AGENT_OPS_DIR:-$HOME/.agent-ops}; LOOP=${OPS_LOOP:-fold}
CHECK=${FOLD_CHECK:-$OPS/checks/$LOOP.py}; day=$(date +%F)
save() { if [ -n "${FOLD_SAVE:-}" ]; then $FOLD_SAVE "$@"; else git -C "$OPS" add -- "${@:2}" && git -C "$OPS" commit -qm "$1" -- "${@:2}" && git -C "$OPS" push -q; fi; }
pick=$(python3 "$F/fold.py" --json) || exit 1
due=$(jq -c '.due // empty' <<<"$pick"); reports=$(jq -r .reports <<<"$pick"); mkdir -p "$reports"
[ -n "$due" ] || exec "$OPS/bin/ops-check" -l "$LOOP" -- echo "fold: nothing grew since its last fold"
file=$(jq -r .file <<<"$due"); merge=$(jq -r .merge <<<"$due"); report="$reports/$day.md"
real="$(cd "$(dirname "$file")" && pwd -P)/$(basename "$file")"  # git gives the toplevel with symlinks resolved
top=$(git -C "$(dirname "$real")" rev-parse --show-toplevel) || exit 1; rel=${real#"$top"/}
git -C "$top" fetch -q origin || exit 1
main=$(git -C "$top" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/main); base=$(git -C "$top" rev-parse "$main")
T=$(mktemp -d); wt="$T/wt"; branch="fold/$day-$(tr '/A-Z_' '-a-z-' <<<"${rel%.md}")"; trap 'rm -rf "$T"' EXIT
git -C "$top" worktree add -q -b "$branch" "$wt" "$base" || exit 1
trap 'git -C "$top" worktree remove --force "$wt"; git -C "$top" branch -D "$branch"; rm -rf "$T"' EXIT  # only once it made them
work="$wt/$rel"; cp "$work" "$T/before.md"; rm -f "$report"  # a stale report must not pass for this run's
(cd "$wt" && "$OPS/bin/claude-run" -p "Run the fold pass in $F/CONSOLIDATE.md (section \"Fold pass\") on $work. Its archive is $(basename "$rel" .md).archive.md beside it. The file as it was is $T/before.md. Write the run's report to $report. Today is $day." \
  --max-turns 80 --max-budget-usd "${FOLD_BUDGET:-5}" --permission-mode dontAsk --add-dir "$reports" --add-dir "$F" \
  --tools Read Write Edit Glob Grep Task --allowedTools Read Write Edit Glob Grep Task)
"$OPS/bin/ops-check" -l "$LOOP" -- python3 "$CHECK" "$work" "$base" "$report" || exit 1
done_() { python3 "$F/fold.py" --record "$file" "$(wc -c <"$work" | tr -d ' ')" && save "fold $day $(basename "$rel")" "$report" "$(jq -r .state <<<"$pick")"; }
[ -z "$(git -C "$wt" status --porcelain)" ] && { done_; exit; }  # nothing folded: the report says why
archive="$(dirname "$rel")/$(basename "$rel" .md).archive.md"; archive=${archive#./}
git -C "$wt" add -- "$rel" "$archive" && git -C "$wt" commit -qm "Fold $(basename "$rel"): patches into principles ($day)" && git -C "$wt" push -q -u origin "$branch" || exit 1
url=$(cd "$wt" && gh pr create --head "$branch" --title "Fold $(basename "$rel") ($day)" --body-file "$report") || exit 1
echo "$url"; done_  # recorded only once the PR exists, so a failed push or PR is picked again next run
[ "$merge" = true ] && grade=$(grep -m1 -E '^\W*Reviewer: A\b' "$report") || exit 0
gh pr comment "$url" --body "**Grade: A** from the fold run's fresh-context reviewer: ${grade#*Reviewer: }" && gh pr merge "$url" --squash
exit 0; }
