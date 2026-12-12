# Loop catalog

The loop types a product ends up needing, taken from the fleet that runs OpenWhen and a handful of side projects. `skills/plan-loops` reads a project and picks from this list. Start with the fewest loops that cover the product's real risks: one loop that runs well beats five that page you.

A loop is a trigger, one job written down as a charter (`docs/AGENT_LOOP.md`), an outcome check with no model in it, and a ledger line per run (`bin/claude-run`, `bin/ops-check`), all from [agent-ops-kit](https://github.com/albertnahas/agent-ops-kit). Anything missing one of those isn't a loop yet. Daemons, dashboards and model-free watchers are services: they go in the registry's Services table, not its loop table.

**Output read by** says who usually reads each kind of loop's output after its own check passes: another loop (daily ops grades the fix agent's PRs), a script (the heartbeat), or you. In the registry that is the loop's **Parent**: the one loop that reads it, writes its Orders and takes its escalations, so an output nobody checks can't go unnoticed. Daily ops is usually the Parent of the loops it already reads (growth, social, fix on demand). Strategy, support, incident and the per-person loops usually have the project's manager or the chief of staff. Only the chief of staff messages you, so incident and payment watchers usually go in the Break-glass table instead. See "Supervisors and Orders" and "Budgets" in the [playbook](FACTORY_PLAYBOOK.md), and the [glossary](GLOSSARY.md).

## Per product

| Loop | Needs it when | Trigger | Output | Outcome check | Output read by | Cost |
|---|---|---|---|---|---|---|
| **Daily ops** | it has users or revenue | daily, early | a report PR with metrics, anomalies and fixes; sweeps and grades open PRs | the report PR exists for today with every section | you, reading the report; grades by a fresh-context grader | $1 to 5 a run |
| **Smoke test** | it has a deploy that can break a journey | daily, before you wake | pass or fail per journey | the test runner's exit | heartbeat; daily ops reads failures | free (no model) |
| **Support desk** | strangers can email or chat you | on a ticket | a reply sent, or an escalation with a one-tap decision | the server checks every reply before it sends | you, on escalations; daily ops reads the ticket log | cents a ticket |
| **Fix on demand** | support escalates bugs | on "fix it" | a fix PR | the PR exists and CI is green | daily ops, which grades and merges | $1 to 3 a fix |
| **Incident** | it has an uptime probe | on an alert | a diagnosis in the incident row, a fix PR when obvious | the row has a diagnosis | you | $1 to 3 an incident |
| **Growth** | it needs traffic: SEO, pages, experiments | weekly | one shipped page or experiment as a PR, the last week's numbers | the PR exists and links its metric | daily ops grades it; strategy reads the numbers | $2 to 6 a run |
| **Social** | it has an audience channel | one to four sittings a day | posts and replies | each post reads back from the platform | you, on the dates you set; the post's numbers | $0.5 to 2 a sitting |
| **Strategy** | it's past launch and earns or could | monthly | a memo of at most `bets_per_memo` bets, each with a test answered within `bet_test_days`, a yes number and a kill rule | the memo has a ceiling, the bets and their read dates | you: approve, reject or defer by its deadline | $3 to 8 a run |

## Per person (the fleet itself)

| Loop | Needs it when | Trigger | Output | Outcome check | Output read by | Cost |
|---|---|---|---|---|---|---|
| **Heartbeat** | always: the kit's built-in, written with your first loop | daily | alerts on failed, silent and costly loops; `COSTS.md` | its own liveness line | a cloud watch that alerts if the heartbeat goes quiet | free |
| **Cloud watch** | the heartbeat runs on a laptop | daily, in the cloud | an alert if the heartbeat stopped | the routine's run status | you | cents |
| **Chief of staff** | one-off work has no owning loop: the kit's opt-in built-in, `new-loop --chief` | daily | due queue items done, follow-ups added as new lines | the queue parses and nothing due is left untouched | you, through owner-you lines | $1 to 3 a run |
| **Fleet dashboard** | you can't name every loop from memory | twice a day (model-free build) | `fleet/dashboard.html`, optionally the claude.ai dashboard | the sync receipt matches the data | you | free; sync cents |
| **Radar** | you want to hear about jobs, events, papers or competitors | weekly | a digest with links | the digest was sent and has entries | you | $0.5 to 2 a run |
| **Fold pass** | a playbook or charter grows a rule per surprise | weekly | one rule file's patches folded into the principles they patch, the patches moved word for word to its archive, a dated report, a PR | `consolidate/fold.py check`: nothing lost, the file smaller, a fresh reviewer's grade | its reviewer, which grades it; the repo's PR sweep where it has one | $2 to 5 a run |

## Rules that came from running these

- **A check reads something the run didn't write.** "The report says it posted" is not a check; the post reading back from the platform is. A check that only reads the agent's own words passes on a run that lied.
- **A crash can look like success.** A Claude run that dies on a usage limit still says `subtype: success`; its exit code doesn't. `ops-check` fails when the loop's last ledger line is a crashed run.
- **Every runner names its loop** (`OPS_LOOP`). Unnamed runs can't be costed or alerted on.
- **Chronic failure:** a check failing 3 of its last 7 runs is broken, either the loop or the check. The day it turns Flaky, its owner writes a fix-by date on a queue line, sized to the fix; a loop not fixed by then is paused.
- **Nobody reads it:** a loop whose output changed no decision, PR or post between two of its Next checks is retired at the second.
- **Attention is the budget.** At most one message a day to you across the whole fleet. When it goes over, merge alerts or raise thresholds; don't add a loop that pings you.
- **Where it runs** follows the kit's [RUNTIMES.md](https://github.com/albertnahas/agent-ops-kit/blob/main/docs/RUNTIMES.md), and every runtime leaves a ledger line the heartbeat reads.
