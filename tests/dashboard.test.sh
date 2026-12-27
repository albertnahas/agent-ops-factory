#!/usr/bin/env bash
# Checks the dashboard page itself in headless Chromium: the Feeds grid shades each day by what it asks of you, the first screen leads with the products and three things that need you, the
# Factory stays fast on dense check graphs and in a big fleet, one drawer serves every loop, and rows the
# builder may let through (a name that isn't a string, a loop named you or nobody, a due that isn't a date, a right-to-left
# or very long project) still draw every tab, and a loop mid-run glows and stops glowing on its own.
# Usage: tests/dashboard.test.sh   Needs bash, python3, node and Playwright (PLAYWRIGHT=<path to its index.mjs> if node
# can't find it). Without Playwright it fails, unless DASHBOARD_TEST=skip. Writes only to a temp folder.
set -uo pipefail
cd "$(dirname "$0")/.."
export AGENT_OPS_DIR=$(mktemp -d)
export AGENT_OPS_KIT="$PWD/tests/kit"  # the test copy of the kit's question spec, never the real kit
trap '[ -n "${KEEP:-}" ] || rm -rf "$AGENT_OPS_DIR"' EXIT
[ -n "${KEEP:-}" ] && echo "kept $AGENT_OPS_DIR"
fail=0
expect() { if eval "$2"; then echo "ok    $1"; else echo "FAIL  $1"; fail=1; fi; }
echo "{\"launch_agents\": \"$AGENT_OPS_DIR/none\"}" > "$AGENT_OPS_DIR/fleet.json"
# fixture <name> < rows (loop|project|read by): builds the dashboard from a registry of those rows, saved as <name>.html
fixture() {
  { printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by |\n|---|---|---|---|---|---|---|---|\n'
    while IFS='|' read -r l p c; do echo "| $l | $p | cloud | routine:$l | daily | | | $c |"; done; } > "$AGENT_OPS_DIR/REGISTRY.md"
  python3 fleet/fleet.py >/dev/null && cp "$AGENT_OPS_DIR/fleet/dashboard.html" "$AGENT_OPS_DIR/$1.html"
}
# 12 loops that each check the other 11, and 40 loops that each check the two after: n! and 2^n paths through the graph.
# One loop in a second project, so the page has a scope to pick.
{ for i in $(seq 0 11); do echo "n$i|Shop|$(seq 0 11 | grep -vx "$i" | sed 's/^/n/' | paste -sd, - | sed 's/,/, /g')"; done; echo "solo|Blog|you"; } | fixture clique
{ for i in $(seq 0 39); do echo "l$i|Shop|$( [ $i -lt 38 ] && echo "l$((i + 1)), l$((i + 2))" || echo you)"; done; echo "solo|Blog|you"; } | fixture ladder
# rows straight into the page, past whatever the builder checks: a project pulled into Shop's scope by its checker, then
# names that aren't strings, loops named you and nobody, right-to-left and combining-mark projects, and dues that aren't dates
printf 'shop1|Shop|ops-a\nops-a|Ops|you\n' | fixture odd
python3 - "$AGENT_OPS_DIR" <<'EOF'
import json, sys; sys.path.insert(0, "fleet"); from fleet import html, C
loops, waiting = (json.loads((C["out"] / f"{n}.json").read_text()) for n in ("loops", "waiting"))
row = next(r for r in loops["rows"] if r["loop"] == "ops-a")
loops["rows"] += [{**row, "loop": n, "project": p, "scope": p, "read_by": c} for n, p, c in
                  ((5, "Shop", "you"), (None, "Shop", "you"), ("you", "Shop", "ops-a"), ("nobody", "Shop", "you"), ("lonely", "Shop", ""),
                   ("لولאת-חנות-loop", "לולאת-חנות", "you"), ("zalgo-loop", "Zalgo-Z̷̢͓̈́a̸̧̛l̶g̷o̶", "you"), ("long-loop", "P" * 255, "you"))]
loops["rows"].append({**row, "loop": "stray", "project": "Unregistered", "scope": "Unregistered", "status": "unregistered", "detail": None, "read_by": None})
item = {"title": "Pick a price", "tag": "Decision", "source": "Queue", "kind": "Queue", "item": "Pick a price", "action": "decide",
        "where": "queue (decision)", "link": None, "since": None, "project": "", "scope": "General"}
waiting["rows"] = [{**item, "title": f"due {d}", "due": d} for d in ("tomorrow", "2026-13-45", "99999-01-01", "", None, "2026-11-01", "2099-01-01")]
scope = {r["loop"]: r["scope"] for r in loops["rows"]}
change = lambda i, loop, **k: {"id": f"c{i}", "date": f"2026-11-0{i}", "loop": loop, "scope": scope[loop], "pr": f"https://github.com/o/r/pull/{i}",
                               "change": f"Change {i} to {loop}", "trace": "https://example.com/run/1\nruns.jsonl:12", "hypothesis": "the fetch times out",
                               "metric": "pass rate", "better": "higher", "targets": "lacks: Published", "runs": 1, "read_date": "2099-01-01",
                               "outcome": "pending", "moved": None, "result": None, "revert_pr": None, **k}
changes = [change(7, "shop1", outcome="kept", moved=True, pass_rate_before=0.5, pass_rate_after=1, baseline=40, after=50), change(6, "shop1", outcome="closed"), change(5, "shop1", outcome="closed"), change(4, "ops-a", outcome="kept", moved=True), change(3, "shop1"), change(2, "shop1", outcome="reverted", revert_pr="https://github.com/o/r/pull/9"),
           change(1, "shop1", outcome="kept", moved=True, pass_rate_after=1, baseline=30, after=45, result="the failure 'lacks: Published' is gone over 1 run; checks passed 100% vs 40% before")]
mission = ("Keep the shop's prices honest and its checkout working every day, so nobody has to look.\n\n"
           "## Good\n\n- **Floor:** at least 62% of checks pass in 30 days\n- **Source:** the `checks` table\n\n"
           "## Hard limits\n\n- Never change a price or refund an order on its own\n- Never email a customer")
kpi = {"shop1": {"mission": mission, "impact": "Sent <script>window.won = 1</script> 12 events", "impact_tier": "users", "impact_at": "2026-11-21", "impact_link": "https://github.com/o/r/pull/7", "impact_known": True, "improver": True, "pass_rate": 0.8, "friction": "the <script>window.rubbed = 1</script> fetch timed out twice; cache the page", "friction_at": "2026-11-21T12:30", "floor": "at least 62%", "kpi": "below", "kpi_value": 50, "kpi_bar": 62, "kpi_of": 2, "kpi_attempts": 1, "kpi_since": "2026-11-15", "kpi_escalated": False, "kpi_as_of": "2026-11-21"},
       "ops-a": {"handle": "ask", "stands": "Answers Seekers Kindly", "floor": "at most 3", "kpi": "met", "kpi_value": 2, "target": "at most 1", "target_value": 1, "target_state": "below", "achievements": "2026-11-26 | at most 2 | 2\n2026-11-05 | at most 4 tickets | 3", "next_check": "2026-12-07"}, "lonely": {"mission": "Plain <b>bold</b> and <script>window.pwned = 1</script> **text**", "kpi": "measured", "kpi_value": 5, "kpi_better": "higher", "kpi_as_of": "2026-11-22", "kpi_since": 7},
       "nobody": {"impact_known": True, "missed": "no reply went out: <b>the inbox</b> was locked", "missed_at": "2026-11-22", "friction": "nothing slowed it down", "improver": False, "floor": "at least 2", "kpi": "below", "kpi_value": 1, "kpi_bar": 2, "kpi_since": "2026-11-20", "kpi_as_of": "2026-11-21"}}
for r in loops["rows"]: r.update(kpi.get(r["loop"], {}))
said = lambda **k: {"at": None, "kind": "order", "from": None, "to": None, "loop": None, "text": "Hold the price", "read_date": None,
                    "link": "https://github.com/o/r/blob/main/orders.md", "prs": None, "scope": "Shop", **k}
talk = [said(at="2026-11-25T08:11", kind="message", to="you", text="Three things for you today", scope="General"),
        said(at="2026-11-25", kind="escalation", **{"from": "shop1"}, to="ops-a", loop="shop1", text="Price needs the founder " * 12),
        said(at="2026-11-24", kind="change", **{"from": "strategy"}, to="shop1", loop="shop1", text="Price held after the read (#7, #8)", prs="o/r#7:merged o/r#8:open o/r#9:bogus"),
        said(kind="order", **{"from": "you"}, to="shop1", loop="shop1", read_date="2026-12-01")]
html(loops["rows"], waiting["rows"], loops["meta"], "Loop fleet", changes, heard=(talk, loops["meta"][:1]))
EOF
cp "$AGENT_OPS_DIR/fleet/dashboard.html" "$AGENT_OPS_DIR/odd.html"
# a fleet of 70: Shop has 30 loops, 22 of them failing, and Blog 40 healthy ones
python3 - <<'EOF'
import json, sys; sys.path.insert(0, "fleet"); from fleet import html, C
loops = json.loads((C["out"] / "loops.json").read_text())
row = next(r for r in loops["rows"] if r["loop"] == "ops-a")
rows = [{**row, "loop": f"{p.lower()}{i:02d}", "project": p, "scope": p, "read_by": "you", "status": "failing" if p == "Shop" and i < 22 else "healthy"}
        for p, n in (("Shop", 30), ("Blog", 40)) for i in range(n)]
html(rows, [], loops["meta"], "Loop fleet")
EOF
cp "$AGENT_OPS_DIR/fleet/dashboard.html" "$AGENT_OPS_DIR/big.html"

# queue items the page can act on, an applied dismiss whose rebuilt data hasn't landed, and a result the queue changed under;
# ops-a has Improver on and no change yet
python3 - <<'EOF'
import datetime as dt, json, sys; sys.path.insert(0, "fleet"); from fleet import html, C
loops = json.loads((C["out"] / "loops.json").read_text())
day = lambda n: (dt.date.today() + dt.timedelta(days=n)).isoformat()
item = lambda title, tag, due, k: {"title": title, "tag": tag, "source": "Queue", "kind": "Queue", "item": title, "action": "do it", "where": "queue (ops)",
                                   "link": None, "since": None, "project": "", "scope": "General", "due": due, "key": k * 64, "acts": "dismiss extend"}
rows = [item("Renew the domain", "To do", day(3), "a"), item("Pick a price", "Decision", day(5), "b"), item("Send the invoice", "To do", day(-2), "c"),
        item("Already gone", "To do", day(1), "e"), {**item("Review the shop PR", "PR review", None, "f"), "kind": "PR", "key": None, "acts": None}]
at = dt.datetime.now().astimezone().isoformat()
store = {"actions": {}, "applied": {"s1": {"key": "d" * 64, "action": "extend", "to": day(9), "status": "stale", "at": at},
                                    "s2": {"key": "e" * 64, "action": "dismiss", "to": None, "status": "applied", "at": at}}}
talk = [{"at": f"2026-11-2{i}T09:00", "kind": "message", "from": "ops-a", "to": "you", "loop": "ops-a", "text": f"Message {i}", "read_date": None, "link": None, "scope": "Ops"}
        for i in range(7, 0, -1)]
meta = [m for m in loops["meta"] if m["label"] != "Notes to"] + [{"label": "Notes to", "value": "ops-a"}]
spelt = {"handle": "ask", "stands": "Answers Seekers Kindly"}  # a registry that spells its handles out: the rename asks for Stands for
html([{**r, "improver": r["loop"] == "ops-a", **(spelt if r["loop"] == "ops-a" else {})} for r in loops["rows"]], rows, meta, "Loop fleet", store=store, heard=(talk, loops["meta"][:1]))
EOF
cp "$AGENT_OPS_DIR/fleet/dashboard.html" "$AGENT_OPS_DIR/acts.html"
python3 - "$AGENT_OPS_DIR/acts.html" "$AGENT_OPS_DIR/readonly.html" <<'EOF2'
import sys; s = open(sys.argv[1]).read()
a = '"actions": {}'; assert s.count(a) == 1
open(sys.argv[2], "w").write(s.replace(a, '"readonly": true, "actions": {"p1": {"key": "' + "a" * 64 + '", "action": "extend", "to": "2027-01-01", "at": "2026-01-01T09:00:00+00:00"}}'))
EOF2

# check <name> [scope]: the page's JSON line, killed after 30 s so a frozen tab fails rather than hangs
check() { perl -e 'alarm 30; exec @ARGV' node tests/dashboard.check.mjs "$AGENT_OPS_DIR/$1.html" "${2:-}" > "$AGENT_OPS_DIR/$1.json"; }
check clique Shop
if [ $? -eq 2 ]; then
  [ "${DASHBOARD_TEST:-}" = skip ] && { echo "skip  no Playwright, as DASHBOARD_TEST=skip asks"; exit 0; }
  echo "FAIL  no Playwright: install it, set PLAYWRIGHT to its index.mjs, or skip with DASHBOARD_TEST=skip"; exit 1
fi
check ladder Shop; check odd Shop; check big; check acts; check readonly
q() { jq -e "$2" "$AGENT_OPS_DIR/$1.json" >/dev/null 2>&1; }
for f in clique ladder; do
  expect "$f: the Factory tab draws and scopes in under 3 s" "q $f '.ms.factory + .ms.scope < 3000 and .factory.lanes > 0'"
  expect "$f: no page errors" "q $f '.errors == []'"
done
expect "the header's recent chips toggle between the last projects picked; the one showing goes back to All" "q clique '(.recent.before | length) == 2 and (.recent.before | index(\"Shop*\")) != null and .recent.before == (.recent.before | sort_by(rtrimstr(\"*\"))) and .recent.all == \"\" and .recent.back == \"Shop\"'"
expect "Fleet health: doing best is what a loop delivered outside the fleet, as text; furthest behind is what one missed; both in the Factory" "q odd '.board.wins == [[\"shop1 · 21 Nov\", \"Sent <script>window.won = 1</script> 12 events\"]] and .board.far == [[\"nobody · 22 Nov\", \"Missed: no reply went out: <b>the inbox</b> was locked\"]]'"
expect "odd rows: no page errors on either tab"      "q odd '.errors == []'"
expect "odd rows: every loop has a square and, its project opened, a name" "q odd '.loops.names == .loops.want and .loops.squares == .loops.want and .loops.want > 5'"
expect "a lane opens its loop's drawer"             "q odd '.factory.drawer'"
expect "the scoped count counts the lanes it draws; Problems keeps fewer" "q odd '.factory as \$f | (\$f.count | startswith(\"\(\$f.lanes) loops\")) and \$f.problems < \$f.lanes'"
expect "every waiting item is listed, dated or not"  "q odd '.waiting.all == 7 and .waiting.top == 3 and (.waiting.more | startswith(\"4 more waiting\")) and .waiting.rows == 7 and .waiting.sub == \"7 items\" and (.waiting.invalid or .waiting.sheetInvalid | not)'"
expect "a loop's drawer groups its changes under Testing, Confirmed and Reverted, closed ones left out" "q odd '.loops.changes == 4 and .loops.groups == [\"Testing\", \"Confirmed, oldest first\", \"Reverted\"]'"
expect "a loop's drawer shows its latest 1% line as text, and its confirmed changes over time beside its pass rate and Good" "q odd '(.loops.onePct | (.line | test(\"^1%: the <script>window.rubbed = 1</script> fetch timed out twice; cache the page · [0-9]+d ago$\")) and .rubbed == false and .tags == [\"B\"]) and .loops.compound == \"2 confirmed since 1 Nov · now checks 80% · Good 50\" and .loops.moved == [\"Change 1 to shop1\", \"checks 100% · Good 30 → 45\", \"Change 7 to shop1\", \"checks 50% → 100% · Good 40 → 50\"]'"
expect "a 1% line shows with no changes, and a loop with neither has no Changes box" "q odd '.loops.offPct == \"1%: nothing slowed it down\" and .loops.offChanges == 0 and .loops.lonelyChanges == null'"
expect "the Improver card lists the scope's changes and its hit rate, which a closed change doesn't count in" "q odd '.improver.rows == (if .improver.scope == \"Shop\" then 6 else 7 end) and .improver.rate == (if .improver.scope == \"Shop\" then \"2 confirmed of 3 read · 1 testing\" else \"3 confirmed of 4 read · 1 testing\" end) and .improver.detail'"
expect "a fleet with no changes shows no Improver card" "q clique '.improver.rows == 0 and .improver.hidden'"
expect "before its first change the Improver card lists the loops it watches" "q acts '(.improver.hidden | not) and .improver.rows == 1 and (.improver.rate | startswith(\"watches 1 loop,\"))'"
# the form asks the spec's questions in its order and builds the prompt the skill reads, checked against the spec file itself
want() { python3 - "$1" "$2" <<'P'
import json, sys
s, form = json.load(open("tests/kit/skills/new-loop/questions.json")), json.load(open(sys.argv[1]))["form"]
def lines(f, loop=None):
    out = [s["prompt"][f]]
    for q in s[f]:
        v = (q["choices"][0]["value"] if q["kind"] == "choice" else loop if q["id"] == "loop" and loop else ["x", "y"] if q.get("repeat")
             else "a b" if q["kind"] == "longtext" else q.get("default") if q["kind"] in ("number", "integer") else "v-" + q["id"])
        out += [f"{q['id']}: {x}" for x in (v if isinstance(v, list) else [v] if v is not None else [])]
    return "\n".join(out)
ok = {"fields": form["fields"] == [q["id"] for q in s["new"]] and form["editFields"] == [q["id"] for q in s["edit"]],
      "new": form["new"]["prompt"] == lines("new"), "edit": form["edit"]["prompt"] == lines("edit", form["loop"])}[sys.argv[2]]
sys.exit(0 if ok else 1)
P
}
expect "the form asks the spec's questions, in its order" "want $AGENT_OPS_DIR/clique.json fields"
expect "the form offers the skill command to copy, so Claude writes the whole loop" "q clique '.form.skill == \"/demo:new-loop\"'"
expect "the project is picked from the fleet's projects, or typed as a new one" "q clique '(.form.projects | first) == \"None\" and (.form.projects | last) == \"New project…\" and (.form.projects | index(\"Shop\")) != null'"
expect "an empty form asks for each required answer first" "q clique \".form.empty.prompt == null and .form.empty.missing == $(jq '[.new[] | select(.required)] | length' tests/kit/skills/new-loop/questions.json)\""
expect "New loop builds the skill's prompt, with a Copy button" "want $AGENT_OPS_DIR/clique.json new && q clique '.form.new.copy'"
expect "Change this loop builds the edit prompt for that loop, founder route marked" "want $AGENT_OPS_DIR/clique.json edit && q clique '.form.edit.founder == 1 and .form.loop != \"\"'"
expect "the open form and its prompt fit the phone" "q clique '.form.overflow == 0'"
expect "with no question spec there's no builder" "q odd '.form.offered == 0'"
expect "a loop's drawer says the improver may visit it" "q odd '.loops.read | test(\"The improver may change it\")'"
expect "a Good with no bar shows as measured, with which way is better" "q odd '.loops.measured == \"Good: 5 · higher is better · as of 22 Nov · no Floor set\"'"
expect "a handle shows only in its loop's drawer, as an acronym after the name with what it stands for, also on hover" \
  "q odd '.loops.handle.h2 == \"ops-aASK\" and .loops.handle.at == \"ASK\" and .loops.handle.hover == \"Answers Seekers Kindly\" and .loops.handle.stands == \"Answers Seekers Kindly\" and .loops.handle.row == \"ops-a\" and .loops.handle.elsewhere == false'"
expect "a loop below its Floor with no improver comes to you, with no attempts" "q odd '.loops.offGood == \"Good: 1 · Floor at least 2 (below since 20 Nov) · as of 21 Nov\" and .loops.offOwner == \"Needs you: no improver works on this loop. Lift it yourself, or turn the improver on in its registry row.\"'"
expect "a loop's drawer shows its Good against its Floor and its attempts" "q odd '.loops.good == \"Good: 50 · Floor at least 62% (below since 15 Nov) · attempt 1 of 2 · as of 21 Nov\"'"
expect "a loop's goal lists the Targets it met at their checkpoints, newest first" "q odd '.loops.met == [\"Met Target at most 2 at its checkpoint (Good 2) · 26 Nov\", \"Met Target at most 4 at its checkpoint (Good 3) · 5 Nov\"]'"
expect "its Orders say when its supervisor looks next" "q odd '.loops.next == \"Next check 7 Dec\"'"
expect "a loop safe of its Floor shows its Good against its Target, and its supervisor owns the gap" "q odd '.loops.aim == [\"Floor safe, Target not met yet\", \"Its supervisor works toward the Target through its Orders.\", \"Good: 2 · Target at most 1 (below) · Floor at most 3 (safe)\"]'"
expect "Evaluations, in the picked project, shows the fleet KPIs and lists the loops below the bar" "q odd '.evals.rows[\"Loops at or above their Floor\"] == \"0% of measured (0 of 2)\" and .evals.rows[\"Loops whose Good is measured\"] == \"50% (3 of 6)\" and .evals.rows[\"Improver hit rate\"] == \"2 of 3 read changes confirmed\" and .evals.below == 2'"
expect "with no data, every evaluation says not measured, none hidden" "q clique '.evals.rows[\"Loops at or above their Floor\"] == \"not measured\" and .evals.rows[\"Replay\"] == \"not measured\" and (.evals.rows[\"Improver hit rate\"] | startswith(\"not measured\")) and .evals.below == 0'"
expect "nothing is wider than the phone"             "q odd '.ms.overflow == 0'"
expect "Feeds: a post's PRs show their state and open on GitHub, a report's lines open the report" "q odd '.talk.links.prs == [\"merged #7 https://github.com/o/r/pull/7 PR #7, merged\", \"open #8 https://github.com/o/r/pull/8 PR #8, open\"] and (.talk.links.sources | index(\"Open report\")) and (.talk.links.sources | index(\"Open source\"))'"
expect "Feeds: each dated line once, no unknown sender" "q odd '.talk.rows == 3 and (.talk.unknown | not)'"
expect "Feeds: a chip per kind of post, with its count, all on at first" "q odd '.talk.filters.first.chips == [\"Asks1:true\", \"Orders1:true\", \"Messages1:true\", \"Updates0:true\"]'"
expect "Feeds: a chip turned off hides its posts and keeps focus" "q odd '.talk.filters.off.rows == 2 and (.talk.filters.off.kinds | index(\"Message\") | not) and .talk.filters.off.chips[2] == \"Messages1:false\" and .talk.filters.focus == \"messages\"'"
expect "Feeds: the choice survives a reload" "q odd '.talk.filters.reloaded.rows == 2 and .talk.filters.reloaded.chips[2] == \"Messages1:false\"'"
expect "Feeds: with every kind off it says how to get posts back" "q odd '.talk.filters.none.rows == 0 and (.talk.filters.none.empty | test(\"Turn one back on\"))'"
expect "Feeds: turned back on, every post returns" "q odd '.talk.filters.back.rows == 3'"
expect "Feeds grid: a row a project, the one with something waiting on you first; what waits on you is full, an Ask or a word to you medium, news pale; Needs you counts every waiting item" "q odd '.talk.grid.rows == [\"General\", \"Shop\"] and (.talk.grid.cells | sort) == [\"General: 1 post, 7 waiting on you 100%\", \"Shop: 1 post 30%\", \"Shop: 1 post 62%\"] and .talk.grid.key == \"News1Worth a look2Needs you\\(.waiting.all)\"'"
expect "Feeds grid: a mouse on a cell shows it; a click opens that day's posts and waiting items in the drawer, Escape returns to the cell, and a redraw before or after keeps focus on it" "q odd '(.talk.grid.tip | startswith(\"General · \")) and .talk.grid.sheet.title == \"General\" and .talk.grid.sheet.posts == 1 and .talk.grid.sheet.items == 8 and .talk.grid.sheet.focus == \"Close\" and .talk.grid.back and .talk.grid.afterRedraw and .talk.grid.redrawThenClose'"
expect "Feeds: a name opens the loop's drawer: its Mission, latest impact, health, goal, who it works with, Orders now, then the Conversation, focus on Close, as wide as the phone" "q odd '.talk.sheet == \"shop1\" and .talk.sections == [\"Mission\", \"Latest impact\", \"Health\", \"Goal\", \"Works with\", \"Orders now\", \"Conversation\"] and .talk.bubbles > 0 and .talk.focus == \"Close\" and .talk.overflow <= 0 and .talk.inView'"
expect "Feeds: the drawer is modal: the page behind it is inert, Tab stays inside, a redraw keeps focus and scroll" "q odd '.talk.inert and .talk.trapped and .talk.redraw.focus and .talk.redraw.top > 0'"
expect "Feeds: Escape closes the drawer, frees the page and returns to the name clicked" "q odd '.talk.closed'"
expect "Feeds: a name deep in the feed opens the whole drawer in view, the page no wider" "q odd '.talk.deep.scrolled and .talk.deep.fits and .talk.deep.page <= 0'"
expect "Feeds: the composer turns a message into a prompt to copy" "q odd '.talk.compose != null'"
expect "every loop's drawer and row expansion draw, an unregistered one with no detail too" "q odd '.every == [] and .everyCount > 10'"
expect "Feeds: Escape hides a relation tip shown by keyboard focus or hover first, then closes the drawer, with no page error" "q odd '.talk.tip.shown and .talk.tip.hidden and .talk.tip.open and .talk.tip.hover and .talk.tip.hoverHidden and .talk.tip.hoverOpen and .errors == []'"
expect "Feeds: a fleet that said nothing says so" "q clique '.talk.rows == 0'"
expect "a long or right-to-left name keeps its squares in view" "q odd '.loops.inside'"
expect "a big project opens to every loop by name" "q big '.loops.most == 40 and .loops.names == 70'"
# the loop-health page, no registry: Today alone, every job listed, no New loop, nothing thrown
P=$(tests/health-demo.sh "$AGENT_OPS_DIR/health") && perl -e 'alarm 30; exec @ARGV' node tests/dashboard.health.mjs "$P" > "$AGENT_OPS_DIR/health.json"
expect "health: Today alone lists every job by what runs it, already open, offers no New loop, throws nothing and fits the phone" "jq -e '.title == \"Loop health\" and (.tabs | not) and .today and .loops > 0 and .loops == .want and .jobs > 0 and .newLoop == 0 and .sideways == 0 and .errors == []' \"$AGENT_OPS_DIR/health.json\" >/dev/null"
expect "a failing loop opens from its project's row and says so, with a Fix that copies a prompt; Escape closes it" "q big '.back.loop != null and (.back.working | startswith(\"No\")) and .back.fix and .back.closed'"
expect "a big fleet's Factory draws every loop, and Problems only the failing ones" "q big '.factory.lanes == 70 and .factory.problems == 22 and .errors == []'"
expect "acts: an item the page can act on offers 1, 3, 7 and 14 days, 1 picked, beside Extend and Dismiss; a PR offers none" \
  "q acts '.acts.opened.chips == [\"1d:true\", \"3d:false\", \"7d:false\", \"14d:false\"] and (.acts.opened.label | startswith(\"Extend to \")) and .errors == []'"
expect "acts: Extend shows the new date at once, before the store has it, and writes {key, action, to, at}" \
  "q acts '.acts.extendedAt.saved == 0 and .acts.extendedAt.due != .acts.opened.due and .acts.extendedSaved.saved == 1 and .acts.extendedSaved.store[0].to == .acts.want1 and .acts.extendedSaved.store[0].action == \"extend\" and (.acts.extendedSaved.store[0] | keys) == [\"action\", \"at\", \"key\", \"to\"] and .acts.extended.due != .acts.opened.due and .acts.extended.due == .acts.extendedSaved.due'"
expect "acts: the pending line says how many wait since when" "q acts '.acts.extended.pending | test(\"^1 action waiting to reach the queue since [0-9]{2}:[0-9]{2}$\")'"
expect "acts: Undo takes it back at once and deletes the row" "q acts '.acts.undone.due == .acts.opened.due and .acts.undone.pending == null and .acts.undoneSaved.store == []'"
expect "acts: a picked 3 days extends by 3" "q acts '.acts.three.store[0].to == .acts.want3'"
expect "acts: a shut row has its own +1d and Dismiss; +1d extends at once and leaves an Undo" \
  "q acts '(.acts.first.side | length) == 2 and (.acts.first.side[0] | startswith(\"+1d, extend to \")) and .acts.first.side[1] == \"Dismiss\" and .acts.rowExtend.store[0].action == \"extend\" and .acts.rowExtend.side == [\"Undo\"]'"
expect "acts: after +1d focus is on the row's own Undo, and its Undo puts focus back on +1d; the count changes at once" "q acts '.acts.rowFocus == \"undo\" and .acts.rowUndoFocus == \"extend\" and .acts.rowExtend.badge == .acts.rowExtendAt'"
expect "acts: a decision's Dismiss on its row opens it to ask once more" "q acts '.acts.rowAsk.confirm == \"Drops it with no decision taken.\"'"
expect "acts: a decision's Dismiss asks once more, inline, and keeps it until Drop it" \
  "q acts '.acts.asked.confirm == \"Drops it with no decision taken.\" and (.acts.asked.titles | index(\"Pick a price\")) != null and .acts.askFocus and .acts.dropped.store[0].action == \"dismiss\" and (.acts.dropped.titles | index(\"Pick a price\")) == null'"
expect "acts: a dismissed item goes, the badge counts it out, two wait" \
  "q acts '(.acts.two.titles | index(\"Send the invoice\")) == null and .acts.two.badge == \"2\" and (.acts.two.pending | startswith(\"2 actions waiting\")) and (.acts.two.store | length) == 2'"
expect "acts: an applied dismiss stays hidden until the rebuilt data lands" "q acts '(.acts.first.titles | index(\"Already gone\")) == null and (.acts.first.titles | index(\"Renew the domain\")) != null'"
expect "acts: a result the queue had changed under says to act again" "q acts '.acts.first.late | length == 1 and (.[0] | test(\"^Extend to [0-9]+ [A-Z][a-z]+. Changed since you acted. Act again.$\"))'"
expect "acts: a dismiss from search shows what waits, with an Undo" "q acts '.acts.search == {rows: 0, undo: 1}'"
expect "acts: nothing wider than the phone or the desktop, no page errors" "q acts '.acts.overflow <= 0 and .acts.deskOverflow <= 0 and .errors == []'"
expect "acts: a viewer who can't write sees a pending action with no Undo, Extend or Dismiss, and no page error" \
  "q readonly '.acts.readonly.controls == 0 and (.acts.readonly.pending | startswith(\"Due \")) and .errors == []'"
expect "look: the editor opens on the name with the face drawn, and Shuffle draws another" "q acts '.look.focus == \"name\" and .look.before and .look.after and .look.before != .look.after'"
expect "look: a name another loop has says so and saves nothing" "q acts '.look.clash.err == \"Another loop already goes by that name.\" and .look.clash.saved == 0'"
expect "look: a Stands for that doesn't spell the handle says so and saves nothing" "q acts '.look.unspelt.err == \"Stands for needs one capitalised word per letter of the handle, in order.\" and .look.unspelt.saved == 0'"
expect "look: Save shows the new name and handle at once, in the drawer and the list, as one loop action" \
  "q acts '(.look.at.h2 | startswith(\"Night owl\")) and .look.at.at == \"OWL\" and .look.at.row == \"Night owl\" and (.look.saved.store | length) == 1 and (.look.saved.store[0] | .key == \"ops-a\" and .name == \"Night owl\" and .handle == \"owl\" and .stands == \"Overnight Watch Lead\" and (.avatar | test(\"^[a-z]+ [0-9]+$\")))'"
expect "look: it says it waits for the registry, and stays out of the queue's waiting line" "q acts '(.look.saved.lines | index(\"Changed, waiting to reach the registry.\")) != null and (.look.saved.queue | map(select(test(\"owl\"; \"i\"))) | length) == 0'"
expect "look: Undo takes it back, and nothing is wider than the phone" "q acts '.look.undone.row == \"ops-a\" and .look.undone.store == [] and .look.overflow <= 0 and .errors == []'"
expect "look: a viewer who can't write gets no editor" "q readonly '.look.readonly == 0'"
expect "a loop's drawer opens on its Mission's statement, whole and alone, then Read all" "q odd '.chat.mission.sections[0] == \"Mission\" and .chat.mission.shown == [\"Keep the shop'\"'\"'s prices honest and its checkout working every day, so nobody has to look.\"] and .chat.mission.button == \"Read all\"'"
expect "the Mission's ## lines are subheadings, - lines a list, **x** strong, \`x\` code, no markdown left" \
  "q odd '.chat.mission.md == {heads: [\"Good\", \"Hard limits\"], items: [\"Floor: at least 62% of checks pass in 30 days\", \"Source: the checks table\", \"Never change a price or refund an order on its own\", \"Never email a customer\"], strong: [\"Floor:\", \"Source:\"], code: [\"checks\"], marks: false}'"
expect "HTML in a Mission stays literal text, and a Mission of one block has no Read all" "q odd '.chat.literal == {text: \"Plain <b>bold</b> and <script>window.pwned = 1</script> text\", tags: [\"P\", \"STRONG\"], pwned: false, button: null}'"
expect "Read all shows the rest of the Mission, it stays open after a redraw, and Show less folds it again" \
  "q odd '(.chat.missionOpen.shown | length) == 7 and .chat.missionOpen.shown[0] == .chat.mission.shown[0] and .chat.missionOpen.shown[4] == \"Hard limits\" and .chat.missionOpen.button == \"Show less\" and .chat.missionKept == .chat.missionOpen and .chat.missionLess == {shown: .chat.mission.shown, button: \"Read all\"}'"
expect "scrolled past the Mission, a redraw keeps the drawer where it was" "q odd '.chat.scroll == [300, 300, 300]'"
expect "a loop's drawer shows its latest impact next, as text, dated, with its link" "q odd '.chat.mission.sections[1] == \"Latest impact\" and .chat.mission.win == \"Sent <script>window.won = 1</script> 12 events · 21 Nov\" and .chat.mission.winLink == \"https://github.com/o/r/pull/7\"'"
expect "a loop that hasn't reported its impact says it will from its next run" "q odd '.chat.none.win == \"Not reported yet. It says what it delivered from its next run.\" and .chat.none.winLink == null and .chat.none.winTone == null'"
expect "a delivered impact is good news, a missed one a warning in the same colour as Furthest behind" "q odd '.chat.mission.winTone == \"ok\" and .chat.missed.winTone == \"warn\" and .chat.missed.win == \"Missed: no reply went out: <b>the inbox</b> was locked · 22 Nov\"'"
expect "a loop with no Mission shows no Mission box" "q odd '.chat.none.mission == null and (.chat.none.sections | index(\"Mission\") | not)'"
expect "a Conversation of 5 or fewer shows them all, with no Show more" "q odd '.chat.talk.bubbles == 2 and .chat.talk.more == null'"
expect "a longer Conversation shows the newest 5, then Show more opens the rest in place" "q acts '.chat.talk.bubbles == 5 and .chat.talk.more == \"Show more (2)\" and .chat.talk.newest == \"Message 7\" and .chat.all.bubbles == 7 and (.chat.all.more | not) and .chat.all.newest == \"Message 7\" and .errors == []'"
expect "note: Feeds offers a note box naming who gets it; a note on the picked loop shows at once as not sent yet, then is one row {key, action, text, at}" \
  "q acts '.notes.box.hint == \"Goes to ops-a, who decides at its next run what it becomes: an order, a wake or an answer.\" and .notes.box.disabled and .notes.at.feed[0] == \"you · Note on shop1|Hold the launch a week|Not sent yet\" and .notes.saved.store == [{\"key\": \"shop1\", \"action\": \"note\", \"text\": \"Hold the launch a week\"}] and .notes.saved.cleared and (.notes.saved.queue | length) == 0'"
expect "note: the loop's drawer shows it in its conversation with an Undo, its own box leaves one too, and Undo takes it back" \
  "q acts '(.notes.drawer.bubbles | index(\"Hold the launch a week\")) != null and .notes.drawer.undo and .notes.drawn.store == [\"Hold the launch a week\", \"And skip the email\"] and .notes.undone.store == [\"And skip the email\"] and .notes.overflow <= 0 and .errors == []'"
expect "note: a viewer who can't write gets no note box" "q readonly '.notes.readonly == 0'"
expect "a plain local page offers no actions" "q odd '.acts.offered == false'"

# a registry with a Parent column: one Parent row in a drawer, and a link that keeps pane and project
printf '## Registry\n\n| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Parent | Delivers to | Role |\n|---|---|---|---|---|---|---|---|---|---|\n| boss | Ops | cloud | routine:boss | daily | | | you | | chief |\n| ops | Shop | cloud | routine:ops | daily | | | boss | | manager |\n| fix | Shop | cloud | routine:fix | daily | | | ops | | |\n| digest | Blog | cloud | routine:digest | daily | | | boss | you | |\n' > "$AGENT_OPS_DIR/REGISTRY.md"
python3 fleet/fleet.py >/dev/null && cp "$AGENT_OPS_DIR/fleet/dashboard.html" "$AGENT_OPS_DIR/tree.html"
perl -e 'alarm 30; exec @ARGV' node tests/dashboard.tree.mjs "$AGENT_OPS_DIR/tree.html" > "$AGENT_OPS_DIR/tree.json"
t() { jq -e "$1" "$AGENT_OPS_DIR/tree.json" >/dev/null; }
expect "tree: a loop's drawer names its parent once, one icon, not three" "t '.drawer == [\"Parent ops\"]'"
expect "link: #project=Blog opens Blog" "t '.opened.project == \"Blog\" and .opened.feeds == false'"
expect "link: a picked project and pane go after the #, and a refresh keeps both" "t '.picked.hash == \"#feeds&project=Shop\" and .reloaded == .picked'"
expect "link: a malformed link opens the page anyway, and a link the host encoded whole still reads" "t '.malformed.feeds == false and .encoded.feeds == true and .encoded.project == \"Shop\" and .errors == []'"
expect "link: a project named with & and = survives a refresh, and #project=100% loads the page" "t '.roundtripParam == \"A&B=c\" and .percent.feeds == false and .errors == []'"
expect "link: All projects on the Factory clears the link, and an old #feeds still opens Feeds" "t '.cleared.hash == \"\" and .old.feeds == true and .old.project == \"\" and .errors == []'"

# the cost window, on the demo fleet: its figures, its lists for 7 and 30 days, a loop from it and back, at phone width
bash tests/fleet-demo.sh "$AGENT_OPS_DIR/demo" >/dev/null && perl -e 'alarm 60; exec @ARGV' node tests/dashboard.cost.mjs "$AGENT_OPS_DIR/demo/fleet/dashboard.html" > "$AGENT_OPS_DIR/cost.json"
# living faces: each mood's pose and motion, the variety, the big face in the drawer, still poses with reduced motion
perl -e 'alarm 60; exec @ARGV' node tests/dashboard.faces.mjs "$AGENT_OPS_DIR/demo/fleet/dashboard.html" > "$AGENT_OPS_DIR/faces.json"
fc() { jq -e "$1" "$AGENT_OPS_DIR/faces.json" >/dev/null; }
expect "faces: fine blinks, glances and fidgets; working bobs and works its prop; down greys out under a waving red flag; asleep puts the prop away under drifting Zs; just won hops with sparkles" "fc '.moving.poses | [.ok.eye, .ok.glance, .ok.work] == [\"fx-blink\", \"fx-glance\", \"fx-fidget\"] and [.run.body, .run.work] == [\"fx-bob\", \"fx-work\"] and .fail.flag and .fail.wave == \"fx-wave\" and .fail.grey == \"grayscale(1)\" and (.pause.prop | not) and .pause.drift == \"fx-drift\" and .win.hop == \"fx-hop\" and .win.sparks == 2'"
expect "faces: with reduced motion nothing moves and every pose holds" "fc '[.still.poses[] | .eye, .glance, .body, .work, .wave, .drift, .hop] | map(select(. != null)) | all(. == \"none\")' && fc '.still.poses.fail.flag and .still.poses.pause.zz and .still.poses.win.sparks == 2'"
expect "faces: every demo loop looks different, no two loops of a project share a shirt (or once all are worn, a shirt and hat; past 56, no face repeats), Shuffle picks a free one, each keeps its own time, a failing loop's face is down, every pose stays on its grid and only a healthy loop's comeback is a win" "fc '.moving.big == {shirts: 8, pairs: 56, faces: 70} and .moving.shuffle and .moving.clash == [] and .moving.fits == [] and .moving.wins == [\"win\", \"ok\", \"ok\", \"ok\"] and .moving.distinct == .moving.rows and .moving.times > (.moving.rows / 2) and .moving.failing and .moving.sideways == 0'"
expect "faces: a loop's drawer opens on its face, big, with its mood in a word; nothing threw" "fc '.moving.hero == {first: true, size: \"112\", mood: \"Down\", sideways: 0} and .errors == []'"
# the first screen: the headline, the products, what needs you, and moving between loops
perl -e 'alarm 60; exec @ARGV' node tests/dashboard.first.mjs "$AGENT_OPS_DIR/demo/fleet/dashboard.html" > "$AGENT_OPS_DIR/first.json"
fs() { jq -e "$1" "$AGENT_OPS_DIR/first.json" >/dev/null; }
expect "first: the headline is how far the first product with a goal is from it" "fs '[.desk, .phone][] | .lede == \"Shop is 6 from your goal of 40\"'"
expect "first: the products in the settings' order, each with its number, its goal and floor, or that it has none" "fs '[.desk, .phone][] | .products == [[\"Shop\", \"34 orders a week\", \"Goal 40. Holding its 30 floor\"], [\"Blog\", \"\$1,251 from readers a month\", \"No goal set\"], [\"Mobile app\", \"No business number yet\", null]]'"
expect "first: every other project is behind the scenes, trouble first, and the week's cost last" "fs '.desk.behind[-1] == \"Claude cost this week\" and (.desk.behind | index(\"Ops\")) != null and (.desk.behind | index(\"Shop\")) == null'"
expect "first: three things need you: a pressing kind within a week, then the nearest date, a decision before a to-do" "fs '[.desk, .phone][] | .top == [\"Replace the shop'\"'\"'s old API token\", \"A stockist asks for a price list\", \"Free returns for gift orders\"] and .rest == \"3 more waiting, 1 due by tomorrow\"'"
expect "first: an item opens on your move, before its background" "fs '.desk.move | startswith(\"Your move: \")'"
expect "first: on a phone what needs you comes before the products; nothing is wider than the screen" "fs '.phone.needsFirst and (.desk.needsFirst | not) and .desk.sideways == 0 and .phone.sideways == 0'"
expect "panel: Next and Previous, and the right and left arrow keys, walk the project's loops in the order of its squares, round the end" "fs '[.desk, .phone][] | .walk.names[0:3] == .walk.seen and .walk.back == .walk.names[1] and .walk.round == .walk.names[-1]'"
expect "panel: More stays open from loop to loop, the arrows leave a text field alone, and Escape returns to the loop's name" "fs '[.desk, .phone][] | (.walk.more | . == [false, true]) and .walk.typing and .walk.focus'"
expect "panel: it answers whether the loop works and what its number is" "fs '.desk.answers == [\"Is it working?\", \"Its number\"] and .desk.number == \"34 orders a week\"'"
expect "first: with no products in the settings every project is a row, and the headline is what needs a look" "fs '.plain.heads == [\"Needs you\", \"Loops\"] and (.plain.lede | test(\"^[0-9]+ loops? needs? a look$\"))'"
expect "first: the i button's panel says what the numbers cover and which registry, with nothing left blank" "fs '(.foot | test(\"cover [0-9]{4}.* to [0-9]{4}\")) and (.foot | test(\"REGISTRY.md\")) and (.foot | contains(\"—\") | not)'"
expect "first: a walk from the Factory gives focus back to its lane, and a project picked there is the one Today shows" "fs '.lane and .scoped == [\"Blog\"]'"
expect "search: it finds a service, and a redraw keeps focus on the row" "fs '.service == {rows: [\"payments-watch\"], kept: true}'"
expect "first: small numbers keep their digits, and a service nothing checks doesn't say it works" "fs '.small == \"Shop is 0.04 from your goal of 5\" and (.unchecked | startswith(\"Unknown\"))'"
expect "first: a service in trouble, then a loop below its Floor, comes before every loop being fine" "fs '.plain.fine | (.[0] | test(\"^[0-9]+ services? needs? a look$\")) and .[1] == \"1 loop is below its floor\" and .[2] == \"Every loop is fine\"'"
expect "first: nothing threw" "fs '.errors == []'"
# search on Today and the Review tab, at desktop and phone width
perl -e 'alarm 60; exec @ARGV' node tests/dashboard.review.mjs "$AGENT_OPS_DIR/demo/fleet/dashboard.html" > "$AGENT_OPS_DIR/review.json"
rv() { jq -e "$1" "$AGENT_OPS_DIR/review.json" >/dev/null; }
expect "search: Cmd or Ctrl+K from another tab opens Today with the search focused" "rv '[.desk, .phone][] | .key.pane == \"today\" and .key.focused == \"find\"'"
expect "search: a query shows the loops and waiting items it matches in place of the first screen" "rv '[.desk, .phone][] | .growth.loops == [\"shop-growth\"] and .growth.items == 0 and (.growth.first | not) and .item.items == 1 and .all.first'"
expect "search: with no match it says so" "rv '.desk.none.empty == [\"Nothing matches “zzzz”.\"]'"
expect "search: Escape clears it and the first screen comes back; with a drawer open, / leaves the keyboard to the drawer" "rv '[.desk, .phone][] | .cleared.q == \"\" and (.cleared.loops | length) == 0 and .cleared.first and .drawer.sheet and .drawer.focused != \"find\"'"
expect "review: the last 7 days of reports, newest first by day, each with its 3-line gist, counted on the tab" "rv '[.desk, .phone][] | .first.badge == \"12\" and .first.rows == 12 and .first.days[0:2] == [\"Today\", \"Yesterday\"] and (.first.days | length) == 6 and .first.gist and (.first.label | startswith(\"Looks good, \")) and .first.sideways == 0'"
expect "review: Looks good clears one, counts it out and moves focus to the next; a reload keeps it and the link opens Review" "rv '[.desk, .phone][] | .one.badge == \"11\" and .one.rows == 11 and .one.focus == \"ok\" and .one.more == \"Show 1 read\" and .kept.badge == \"11\" and .hash == \"#review\"'"
expect "review: a report two loops share is one item naming both; Mark unread puts focus on the one put back; Feeds keeps a loop's newest report only" "rv '[.desk, .phone][] | .first.shared > 0 and .undone.focusKey == .undone.want and .feeds'"
expect "review: blocked storage still clears for the page's life, and a reader behind the builder's time zone sees today's reports as Today" "rv '.odd.first.days[0] == \"Today\" and (.odd.first.days | map(select(. == \"Today\")) | length) == 1 and .odd.one.badge == ((.odd.first.badge | tonumber) - 1 | tostring)'"
expect "review: the read ones show on request, and Mark unread puts one back; nothing threw" "rv '[.desk, .phone][] | .shown.read == 1 and .undone.badge == \"12\" and .undone.read == 0' && rv '.errors == []'"
# the Factory's timeline, at desktop and phone width
perl -e 'alarm 60; exec @ARGV' node tests/dashboard.views.mjs "$AGENT_OPS_DIR/demo/fleet/dashboard.html" > "$AGENT_OPS_DIR/views.json"
v() { jq -e "$1" "$AGENT_OPS_DIR/views.json" >/dev/null; }
expect "views: the Timeline has a lane for every loop, each named with what it shows, a now line and a key" "v '[.desk, .phone][] | .timeline.lanes == .loops and .timeline.named and .timeline.now and .timeline.key == [\"Passed\", \"Failed\", \"Next run\", \"Due, not run\"] and .timeline.sideways == 0'"
expect "views: a lane opens its loop's drawer, Escape gives focus back to the lane after a minute's redraw, the next keeps it there" "v '[.desk, .phone][] | .opened != null and .focus and .minute and .stays' && v '.errors == []'"
expect "views: the Timeline's hours are the viewer's own whole hours, half an hour off UTC too, and its runs an hour are named" "v '[.desk, .phone][] | .timeline.hours and (.timeline.load | test(\"^(Runs an hour, the most [0-9]+ at [0-9]{2}:00|No runs in this window)$\"))'"
expect "views: a silent loop due before the window gets its mark at the left edge, named with the day it was due" "v '[.desk, .phone][] | .late.left == \"0%\" and .late.title == .late.want'"
c() { jq -e "$1" "$AGENT_OPS_DIR/cost.json" >/dev/null; }
expect "cost: the first screen shows this week's cost, and the window opens on it with last week and 30 days" "c '(.pill | test(\"^Claude cost this week\\\\\$[0-9]+\$\")) and .week.title == \"Cost\" and (.week.vs | test(\"last week, (up|down) [0-9]+% · \\\\\$[0-9]+ in the last 30 days\$\"))'"
expect "cost: a bar a day for 30 days, the last 7 in colour" "c '.week.bars == 30 and .week.now == 7'"
expect "cost: a run over 3x its usual and money on failed runs are flagged" "c '(.week.flags[0] | startswith(\"shop-daily-ops: its last run cost \$4.10 of its own work, over 3 times its usual\")) and (.week.flags[1] | test(\"went on [0-9]+ failed runs? this week, most in \"))'"
expect "cost: by loop, project and model, dearest first; the loops add up to the 30 days" "c '(.month.lists | keys) == [\"By Claude model\", \"By loop\", \"By project\"] and (.month.lists[] | map(.[1]) | . == (sort | reverse)) and ((.month.lists[\"By loop\"] | map(.[1]) | add) - (.month.vs | capture(\"(?<n>[0-9,]+) in the last 30\").n | gsub(\",\"; \"\") | tonumber) | fabs < 1)'"
expect "cost: older runs are Model unknown, newer ones by model, with no run count there" "c '[.month.lists[\"By Claude model\"][][0]] | index(\"Model unknown\") != null and index(\"Opus 5.5\") != null' && c 'all(.month.lists[\"By Claude model\"][]; .[2] | test(\"^[0-9]+%\$\"))'"
expect "cost: a loop opens its drawer, Back returns to Cost, Escape closes; Fleet health shows the same 30 days" "c '(.month.vs | capture(\"(?<n>\\\\\$[0-9,]+) in the last 30\").n) as \$n | .loop.title == \"shop-social-morning\" and .back == \"Cost\" and .closed and (.health | startswith(\$n + \" in 30 days\"))'"
expect "cost: says once what the cost is and isn't; no page errors; nothing wider than the phone" "c '(.week.note | test(\"API-equivalent.*Paid APIs\")) and .errors == [] and .week.width == 0 and .month.width == 0'"

# a loop mid-run, on the same demo: its tile glows, its face bobs and blinks, a bar fills toward its usual length, and it
# stops once the builder's trust in the run runs out, at phone width, on the desktop and with reduced motion
perl -e 'alarm 90; exec @ARGV' node tests/dashboard.busy.mjs "$AGENT_OPS_DIR/demo/fleet/dashboard.html" > "$AGENT_OPS_DIR/busy.json"
b() { jq -e "$1" "$AGENT_OPS_DIR/busy.json" >/dev/null; }
expect "busy: two running loops shine green like a failing one does red, and their faces bob and work their prop, on the phone; the one whose trust ran out before the page opened doesn't" "b '.phone.busy == [\"blog-writer\", \"shop-daily-ops\"] and .phone.faces == 2 and [.phone.glow, .phone.bob, .phone.work] == [\"fx-shine\", \"fx-bob\", \"fx-work\"]'"
expect "busy: a bar fills toward the usual length, and slides once a run is past it; the tooltip says since when and how long it usually takes" "b '.phone.bars == [\"fx-prog\", \"fx-prog over\"] and (.phone.title | test(\"^Running now, since [0-9]{2}:[0-9]{2}, usually about [0-9]+ min\$\"))'"
expect "busy: a run stops glowing by itself once its trust runs out, with no new data, and no row changes size" "b '.later.busy == [\"shop-daily-ops\"] and .later.faces == 1 and .later.size == .phone.size'"
expect "busy: a running loop's square pulses with its row shut; reduced motion keeps the green marks and bar, with nothing moving" "b '.shut == {live: 2, pulse: \"fx-live\"} and .still.busy == .phone.busy and [.still.glow, .still.bob, .still.work] == [\"none\", \"none\", \"none\"]'"
expect "busy: no page errors; nothing wider than the phone" "b '.errors == [] and .phone.width == 0 and .still.width == 0'"

# the project lens, on the demo with made-up code health for Shop: a chip a project with a codebase, its strip above its
# loops, numbers as written, Not measured where there's no source, at phone width and desktop
python3 - "$AGENT_OPS_DIR/demo" <<'P'
import json, os, sys
d = sys.argv[1]; os.environ.update(AGENT_OPS_DIR=d, FLEET_CONFIG=f"{d}/fleet.json"); sys.path.insert(0, "fleet")
from fleet import html
load = lambda n: json.load(open(f"{d}/fleet/{n}.json"))
base = {"repo": "me/shop", "project": "Shop", "scope": "Shop", "as_of": "2026-12-04"}
code = [{**base, "kind": "repo", "branch": "main", "git": True, "deploys": 12.5, "direct": 3.0, "lead": 0.4, "failure": 0.042, "restore": None, "incidents": None,
         "merged": 50, "graded": 40, "first_a": 0.625, "open_x": 2, "oldest_x_days": 9, "ci": 0.98, "ci_of": 50, "by_loop": 0.3, "cost_per_merge": 1.25,
         "deploys_weeks": "8,9,10,,12,13,14,11,12,12,13,14", "direct_weeks": "", "lead_weeks": "0.5,0.4", "failure_weeks": "0,0.1,0,,,,,,,,0.05,", "restore_weeks": "", "undone_prs": "#3 fixed", "sessions": "fix/ 4, claude/ 2", "open_incidents": None},
        {**base, "kind": "hotspot", "path": "src/a/very/long/path/that/does/not/fit/on/a/phone/screen/at/all/checkout.ts", "changes": 14, "undone": 2},
        {**base, "kind": "hotspot", "path": "README.md", "changes": 6, "undone": 0}]
html(load("loops")["rows"], load("waiting")["rows"], load("loops")["meta"], "Loop fleet", code=code)
P
perl -e 'alarm 60; exec @ARGV' node tests/dashboard.code.mjs "$AGENT_OPS_DIR/demo/fleet/dashboard.html" > "$AGENT_OPS_DIR/code.json"
k() { jq -e "$1" "$AGENT_OPS_DIR/code.json" >/dev/null; }
expect "lens: All and each project with a codebase; All shows no strip and every loop, a project its own" "k '.phone.chips == [\"All\", \"Shop\"] and .phone.views.All.repos == [] and .phone.views.Shop.lanes == 10 and .phone.views.All.lanes == 31'"
expect "lens: Shop shows its repo, the four numbers as written and Not measured with no incident source" "k '.desktop.views.Shop.repos == [\"shop\"] and .desktop.views.Shop.tiles == [\"Deploys a week: 12.5\", \"Lead time: 24 min\", \"Change failure: 4.2%\", \"Time to restore: Not measured\"]'"
expect "lens: the factory line and hotspots, the undone one flagged; the pick is in the link and the chip" "k '(.phone.views.Shop.facts | test(\"63% first-pass A of 40 graded.*2 founder PRs open, oldest 9 days.*98% CI passed on main.*1[.]25 loop cost per merged PR.*30% of merges by loops, the rest by sessions.*Sessions branched from fix/ 4\")) and .phone.views.Shop.hot == 2 and .phone.views.Shop.flagged == 1 and .phone.views.Shop.link == \"#factory&project=Shop\" and .phone.views.Shop.pressed == \"Shop\"'"
expect "lens: a repo's card is folded to its title row, and a click opens it to its numbers" "k 'all(.phone.views.Shop, .desktop.views.Shop; .closed == [{open: false, rows: [\"SUMMARY\"]}] and .opened[0].open and (.opened[0].rows | index(\"DIV\")))'"
expect "lens: no page errors; nothing wider than the phone" "k '.errors == [] and all(.phone.views[]; .sideways == 0)'"

# the local page between builds: running.js beside it (what fleet.py --running rewrites) is read every 10 s with no reload,
# on a demo of its own, since the lens above redraws the shared one without its New loop form
bash tests/fleet-demo.sh "$AGENT_OPS_DIR/live" >/dev/null && perl -e 'alarm 120; exec @ARGV' node tests/dashboard.live.mjs "$AGENT_OPS_DIR/live/fleet/dashboard.html" shop-daily-ops > "$AGENT_OPS_DIR/live.json"
v() { jq -e "$1" "$AGENT_OPS_DIR/live.json" >/dev/null; }
expect "live: a run in running.js glows within one poll with no reload, and leaves within one once the file drops it" "v '.before == [] and .on == [\"shop-daily-ops\"] and .inS <= 12 and .off == [] and .outS <= 12'"
expect "live: a drawer's half-typed message keeps its text, focus and caret through the redraw; a stale running.js is ignored; no page errors" "v '.draft == \"half a thought\" and .focused == \"TEXTAREA 14\" and .stale == [] and .errors == []'"
expect "live: nothing redraws while only a run's trust moves on; a New loop form keeps its field through a redraw" "v '.still and .form'"

[ "$fail" -eq 0 ] && echo "all passed" || { echo "some failed"; exit 1; }
