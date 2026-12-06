#!/usr/bin/env bash
# Checks each loop's latest achievement (fleet.py's win): the newest of a Target it met, a passing check that moved its Good
# the better way, and a passing check's own line; a failed, idle or zero run is none; on one day a met Target beats a Good
# that moved, which beats a plain line; a line repeated unchanged dates from the first pass that said it; nothing older than
# 30 days counts, though a line repeated since before then still does; the link is the report of that day, else the PR
# its line names. Made-up registry, charters and ledger only.
# Usage: tests/win.test.sh   Needs bash, jq, git and python3. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d) FLEET_NOW=2026-11-26T10:00:00
D=$AGENT_OPS_DIR
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" "$D/docs/orders" "$D/docs/reports" && export PATH="$D/bin:$PATH"
printf '#!/bin/sh\nexit 0\n' > "$D/bin/crontab" && chmod +x "$D/bin/crontab"
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo "{\"launch_agents\": \"$D/none\", \"tasks\": \"$D/none\"}" > "$D/fleet.json"
python3 - "$D" <<'PY'
import json, sys
d = sys.argv[1]
# loop: (Floor or None, [(date, check, detail, value, better)])
loops = {
    "failed":  (None, [("2026-11-25T09:00", "fail", "sent 3 emails", None, None)]),
    "idle":    (None, [("2026-11-25T09:00", "pass", "idle: no PR waiting", None, None), ("2026-11-24T09:00", "pass", "ig: nothing to post", None, None)]),
    "zero":    (None, [("2026-11-25T09:00", "pass", "0 fires in 14 days", None, None)]),
    "plain":   (None, [("2026-11-25T09:00", "pass", "good: 4 total\nsent 12 events, email sent", None, None)]),
    "ok":      (None, [("2026-11-25T09:00", "pass", "pass, newest report 2026-11-25", None, None)]),
    "repeat":  (None, [("2026-11-20T09:00", "pass", "queue valid", None, None), ("2026-11-21T09:00", "pass", "queue valid", None, None),
                       ("2026-11-22T09:00", "fail", "queue broken", None, None), ("2026-11-24T09:00", "pass", "queue valid", None, None),
                       ("2026-11-25T09:00", "pass", "queue valid", None, None)]),
    "old":     (None, [("2026-10-20T09:00", "pass", "shipped the guide", None, None)]),
    "newer":   (None, [("2026-11-19T09:00", "pass", None, 3, "higher"), ("2026-11-20T09:00", "pass", None, 8, "higher"),
                       ("2026-11-25T09:00", "pass", "wrote the weekly memo", 8, "higher")]),
    "gain":    (None, [("2026-11-24T09:00", "pass", "good: 3 higher", 3, "higher"), ("2026-11-25T09:00", "pass", "good: 5 higher", 5, "higher")]),
    "fell":    (None, [("2026-11-24T09:00", "pass", None, 5, "higher"), ("2026-11-25T09:00", "pass", "made 1 post", 4, "higher")]),
    "lower":   (None, [("2026-11-24T09:00", "pass", None, 10, "lower"), ("2026-11-25T09:00", "pass", None, 6, "lower")]),
    "failgain":(None, [("2026-11-24T09:00", "pass", None, 3, "higher"), ("2026-11-25T09:00", "fail", "late", 9, "higher")]),
    "floor":   ("at least 4 sales", [("2026-11-24T09:00", "pass", None, 3, "higher"), ("2026-11-25T09:00", "pass", None, 5, "higher")]),
    "sameday": (None, [("2026-11-25T08:00", "pass", "made 2 posts", 7, "higher"), ("2026-11-24T08:00", "pass", None, 5, "higher"),
                       ("2026-11-25T15:00", "pass", "checked again", None, None)]),
    "target":  (None, [("2026-11-24T09:00", "pass", None, 40, "higher"), ("2026-11-25T09:00", "pass", "sold 48", 48, "higher")]),
    "linked":  (None, [("2026-11-25T09:00", "pass", "report PR #494 for 2026-11-25 merged", None, None)]),
    "silent":  (None, []),
    "labelled":(None, [("2026-11-22T09:00", "pass", "idle: not due", None, None), ("2026-11-22T10:00", "pass", "Nothing: not due", None, None),
                       ("2026-11-23T09:00", "pass", "ig: nothing to post: reel done | tt: none due", None, None), ("2026-11-24T09:00", "pass", "none to merge", None, None),
                       ("2026-11-25T09:00", "pass", "press desk ok: 0 emails triaged, 0 drafts", None, None)]),
    "colon":   (None, [("2026-11-22T09:00", "pass", "0 fires in 14 days, each has a fix PR", None, None), ("2026-11-23T09:00", "pass", "merged 4 PRs: no conflicts", None, None)]),
    "parts":   (None, [("2026-11-23T09:00", "pass", "ig: nothing to post | tt: posted 1 video", None, None)]),
    "zeroes":  (None, [("2026-11-23T09:00", "pass", "0 errors, 3 PRs merged", None, None)]),
    "joined":  (None, [("2026-11-21T09:00", "pass", "0 errors and 3 PRs merged", None, None), ("2026-11-22T09:00", "pass", "no failures — shipped 3 PRs", None, None),
                       ("2026-11-23T09:00", "pass", "nothing to merge;queued 3", None, None)]),
    "stale":   (None, [("2026-11-20T09:00", "pass", "shipped the fix", 3, "higher"), ("2026-11-25T21:00", "pass", None, 5, "higher")]),
    "hyphen":  (None, [("2026-11-23T09:00", "pass", "no-code page shipped", None, None)]),
    "steady":  (None, [(f"2026-{m}-{d:02}T09:00", "pass", "queue valid", None, None) for m, d in [("10", x) for x in range(10, 32)] + [("11", x) for x in range(1, 26)]]),
    "routine": (None, [("2026-11-24T21:00", "pass", None, 3, "higher"), ("2026-11-24T23:00", "pass", "shipped the fix", None, None), ("2026-11-25T21:00", "pass", None, 5, "higher")]),
    "earlier": (None, [("2026-11-24T09:00", "pass", "wrote the review", None, None)]),
    "undated": (None, [("2026-11-20T09:00", "pass", "sold 3", None, None)]),
}
reg = ["## Registry", "", "| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by |", "|---|---|---|---|---|---|---|---|"]
runs = []
for loop, (floor, lines) in loops.items():
    reg.append(f"| {loop} | Shop | cloud | routine:{loop} | daily | `docs/{loop}.md` | | you |")
    mission = f"<!-- mission -->\n- **Floor:** {floor}\n<!-- /mission -->\n" if floor else ""
    report = "## Report\n\nWrite `docs/reports/YYYY-MM-DD.md`.\n" if loop in ("ok", "earlier") else ""
    open(f"{d}/docs/{loop}.md", "w").write(f"# {loop}\n\n{mission}{report}")
    runs += [json.dumps({"loop": loop, "date": f"{at}:00", "check": c, **({"detail": t} if t else {}),
                         **({"value": v, "better": b} if v is not None else {})}) for at, c, t, v, b in lines]
open(f"{d}/REGISTRY.md", "w").write("\n".join(reg) + "\n")
open(f"{d}/runs.jsonl", "w").write("\n".join(runs) + "\n")
open(f"{d}/docs/reports/2026-11-25.md", "w").write("# 25 Nov\n")
open(f"{d}/docs/reports/2026-11-24.md", "w").write("# 24 Nov\n")
open(f"{d}/achievements.jsonl", "w").write(json.dumps({"loop": "undated", "target": "at least 2", "value": 3, "checkpoint": None, "file": "~/orders.md"}) + "\n" + json.dumps({"date": "2026-11-25", "loop": "target", "project": "Shop", "target": "at least 45 sales a week",
    "value": 48, "checkpoint": "2026-11-25", "file": "https://github.com/demo/shop/blob/main/docs/orders/target.md"}) + "\n")
PY
# the charters on a GitHub repo's default branch, so their links (and the PR a line names) are on github.com
git -C "$D" init -q -b main && git -C "$D" add docs && git -C "$D" -c user.name=t -c user.email=t@t commit -qm docs
git -C "$D" remote add origin https://github.com/demo/shop.git && git -C "$D" update-ref refs/remotes/origin/main HEAD && git -C "$D" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main

python3 fleet/fleet.py >/dev/null
win() { jq -c --arg l "$1" '.rows[] | select(.loop == $l) | [.win_at, .win] + (if .win_link then [.win_link] else [] end)' "$D/fleet/loops.json"; }
is() { [ "$(win "$1")" = "$2" ] || { echo "      $1: $(win "$1")"; false; }; }
none='[null,null]'
weight() { jq -r --arg l "$1" '.rows[] | select(.loop == $l) | .win_weight' "$D/fleet/loops.json"; }
expect "a win's weight: 2 a met Target, 1 a Good that moved, 0 a plain line" '[ "$(weight target) $(weight gain) $(weight plain)" = "2 1 0" ]'
expect "a failed run is no achievement" "is failed '$none'"
expect "a run that says it did nothing (idle, nothing) is none" "is idle '$none'"
expect "a run that did 0 things is none" "is zero '$none'"
expect "a loop with no check lines has none" "is silent '$none'"
expect "a passing check's line counts, less its Good line, first letter up" "is plain '[\"2026-11-25\",\"Sent 12 events, email sent\"]'"
expect "a leading pass is dropped, and the report of that day is its link" "is ok '[\"2026-11-25\",\"Newest report 2026-11-25\",\"https://github.com/demo/shop/blob/main/docs/reports/2026-11-25.md\"]'"
expect "a line repeated unchanged dates from the first pass that said it, a fail between starts it again" "is repeat '[\"2026-11-24\",\"Queue valid\"]'"
expect "nothing older than 30 days counts" "is old '$none'"
expect "the newest wins: a plain line days after a Good that moved" "is newer '[\"2026-11-25\",\"Wrote the weekly memo\"]'"
expect "a Good that moved the better way is one, with the value it came from" "is gain '[\"2026-11-25\",\"Good 5, up from 3\"]'"
expect "a Good that fell adds nothing to the line" "is fell '[\"2026-11-25\",\"Made 1 post\"]'"
expect "lower is better: a Good that fell moved the right way" "is lower '[\"2026-11-25\",\"Good 6, down from 10\"]'"
expect "a Good that rose on a failed check is none" "is failgain '$none'"
expect "a Good that crossed its Floor says so" "is floor '[\"2026-11-25\",\"Good 5, past its Floor of 4 (was 3)\"]'"
expect "on one day a Good that moved beats a later plain line, and carries its own line" "is sameday '[\"2026-11-25\",\"Made 2 posts · Good 7, up from 5\"]'"
expect "on one day a met Target beats a Good that moved, linked to its Orders" "is target '[\"2026-11-25\",\"Met its Target of at least 45 (Good 48)\",\"https://github.com/demo/shop/blob/main/docs/orders/target.md\"]'"
expect "a line that names a PR links it in the charter's repo" "is linked '[\"2026-11-25\",\"Report PR #494 for 2026-11-25 merged\",\"https://github.com/demo/shop/pull/494\"]'"
expect "a run that did nothing after a label (ok: 0 …), or none, is none" "is labelled '$none'"
expect "a did-nothing word after a colon later in a line hides no work" "is colon '[\"2026-11-23\",\"Merged 4 PRs: no conflicts\"]'"
expect "a line counts when any part of it did something" "is parts '[\"2026-11-23\",\"Ig: nothing to post | tt: posted 1 video\"]'"
expect "a leading 0 with a count above 0 later counts" "is zeroes '[\"2026-11-23\",\"0 errors, 3 PRs merged\"]'"
expect "parts joined by and, a dash or a bare ; are judged apart" "is joined '[\"2026-11-23\",\"Nothing to merge;queued 3\"]'"
expect "a Good with no line of its own takes no line older than a day" "is stale '[\"2026-11-25\",\"Good 5, up from 3\"]'"
expect "no as part of a word is no did-nothing" "is hyphen '[\"2026-11-23\",\"No-code page shipped\"]'"
expect "a line repeated past the window still counts, dated from the first pass that said it" "is steady '[\"2026-10-10\",\"Queue valid\"]'"
expect "a Good with no line of its own takes the line its check last said, even from the day before" "is routine '[\"2026-11-25\",\"Shipped the fix · Good 5, up from 3\"]'"
expect "a day's own report is its link, not only the newest" "is earlier '[\"2026-11-24\",\"Wrote the review\",\"https://github.com/demo/shop/blob/main/docs/reports/2026-11-24.md\"]'"
expect "a met Target with no date, or a link that isn't a web page, is left out" "is undated '[\"2026-11-20\",\"Sold 3\"]'"
exit $fail
