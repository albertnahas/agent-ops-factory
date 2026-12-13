# Loop registry

Every scheduled loop you run, one row each. `fleet/fleet.py` reads the two tables below by their headings, so keep the column names. A loop that isn't here doesn't exist as far as the fleet is concerned, and the dashboard shows any running job with no row as Unregistered.

- **Loop** is the name it logs under (`OPS_LOOP`); for a cloud routine that doesn't log, the routine's name. Letters, digits, `_`, `.` and `-` only, unique ignoring case, and never `you` or `nobody`. A check script at `<checks>/<Loop>.py` is run by the builder when the loop writes no ledger line.
- **Job** is what triggers it: a launchd label, `cron:<script name>` (a crontab line), `routine:<name>` (Claude Code cloud routine) or `task:<id>` (desktop-app scheduled task).
- **Schedule** is for people. A cron in backticks overrides the job's own trigger, for runners that skip some fires. In an override, a day of month and a weekday must both match (`0 8 1-7 * 1` is the first Monday); crontab itself fires on either.
- **Parent** is the one loop that reads this loop's output, writes its Orders (`docs/orders/<name>.md`) and takes anything that needs a person: a loop's name, handle or job, or `you` for the chief of staff alone. One parent per loop and no cycles, so the fleet is a tree, and a loop can be a parent and a child at once. Blank is a gap `--check` reports as nobody reading it. An older registry with Read by, Supervisor and Escalates to columns instead still works: those three links are what Parent sets all at once.
- **Delivers to** (optional) is `you` when you consume the loop's output yourself: a digest, an events list, a draft to send, a decision only you make. The output still reaches you directly, while the Parent keeps its health, Orders and escalations.
- **Role** (optional) is `chief` for your chief of staff, the one loop that may message you (`master` is read as `chief`), or `manager` for the loop that takes its project's escalations (one per project). Once a loop is the chief of staff, `fleet.py --check` fails on any other loop that escalates to you, unless it's in the Break-glass table.
- **Improver** (optional) is `on` to let the fleet's improver (`improver/IMPROVER.md`) change how this loop works; blank means it never does. `fleet.py --check` fails on any other value.
- **Moves** (optional) is the input from its project's brief that the loop exists to move, by the name the brief gives it. Blank is fine: a loop that keeps things running (support, incidents, the heartbeat) moves none. An input no loop moves is an Order for the project's supervisor, not a new loop.
- **Branch** (optional) is the prefix the loop names its PR branches with, like `growth/`, or several split by commas. Code health counts a merge in the loop's project's repos (every repo, for a General loop) as a loop's when its head branch starts with one (`fleet/README.md`, "Code health"); every other merge is a session's.
- **Handle** is the loop's short name for people and other tools: an acronym of 3 to 6 letters that says what the loop does and is easy to say, like `help` for a support loop. Write it in lowercase; the dashboard shows it in capitals. It is an alias, so Parent may use it, and the dashboard shows it only in the loop's drawer, beside its name, with what it stands for under it; everywhere else the loop goes by its own name. `fleet.py --check` fails on a handle that is malformed or already a loop's, service's, job's or another handle's name.
- **Stands for** is what the handle's letters mean: one capitalised word per letter, in order, with any small words between them in lowercase (`Handles Every Letter Problem`, `Reads the Inbox Then Answers`). Once the registry has this column, `fleet.py --check` fails on any loop with no handle of 3 to 6 letters, or whose Stands for doesn't spell it, so every new row needs both. Without the column, a handle stays optional.
- **Avatar** (optional) is the kit its face on the dashboard wears: `chief`, `manager`, `support`, `scout`, `medic`, `writer`, `builder` or `analyst`, and optionally a look from 1 to 999 after it (`writer 42`) that picks the face's skin, the colours of its shirt and gear, its eyes, mouth and cheeks and a mark on its body. With no look, its name picks one, moved on until no other loop in its project wears the same shirt (or, once all eight are worn, the same shirt and hat). Blank means its Role's kit, else one its name picks. The face acts out how the loop is doing: it works its prop while running, goes grey under a red flag and drops its prop when failing, sleeps when paused, and holds its prop up when it's healthy again after a fail. Otherwise it blinks and looks about. A loop's drawer shows it big.
- **Name** (optional) is what people call the loop on the dashboard: up to 32 letters, digits, spaces and `. _ ' -`, and no other loop's. Blank means its Loop less any reverse-domain prefix. The Loop never changes, because its history, checks and readers hang off it.
- The dashboard's **Rename or new face**, in each loop's drawer, sets Name, Handle, Stands for and Avatar for you: Shuffle draws a new kit and look, and Save leaves a change that fleet-sync writes into this file (`fleet/SYNC.md`, Apply), carrying a new handle into every Parent that named the old one. A change that would clash with another loop is dropped, and the drawer says so.
- **Charter** is a backticked path to the loop's charter, which the dashboard links to, with the Orders and latest report the charter names (`fleet/README.md`, "What defines a loop"). Words alone link nothing.
- **Project** groups the dashboard; leave it empty for loops that serve no one project (they show under General, with any project `fleet.json` lists under `general`).

## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Parent | Delivers to | Role | Improver | Moves | Handle | Stands for | Avatar | Name |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| myapp-daily-ops | MyApp | cloud | routine:myapp-daily-ops | daily 06:00 | `myapp/docs/AGENT_LOOP.md` | report PR for today (`checks/myapp-daily-ops.py`) | chief |  | manager | on |  | keel | Keeps Everything Errand-free and Live | manager 7 | Daily ops |
| myapp-smoke | MyApp | mac | com.me.myapp-smoke | daily 05:30 | `myapp/e2e/` | the tests | myapp-daily-ops |  |  |  |  | puff | Pokes the User Flows First |
| digest |  | cloud | routine:digest | weekly Mon 07:00 | `digest/CHARTER.md` | email sent (`checks/digest.py`) | chief | you |  |  |  | wow | Writes Our Week |
| heartbeat |  | mac | com.me.heartbeat | daily 07:00 | `bin/heartbeat.py` | its own liveness line | chief |  |  |  |  | pulse | Pings Unattended Loops for Silent Errors |
| chief |  | mac | com.me.chief | daily 08:00 | `CHIEF.md` | queue is valid (`checks/chief.py`) | you |  | chief |  |  | cos | Chief Of Staff |

## Services

Daemons, dashboards and model-free jobs: they run with no model, so they have no charter, readers or improver. Name one as it logs to the ledger and its checks still count.

| Service | Job | What it is |
|---|---|---|
| Fleet dashboard build | com.me.fleet-build | rebuilds `fleet/dashboard.html` every 30 minutes, no model |
| payments-watch | com.me.payments-watch | hourly script: disputes and refunds |

## Reruns

Which loops `fleet/retry.py` may rerun after a failed run, and the kit's `bin/wake` may start on demand, live in `reruns.json` beside this file, not in a table here, so you can make that one file read-only to every run. `safe` means a rerun can't double what the loop does outside your machine (a post, an upload, an email): it does nothing outward, or its runner checks before acting. Anything else, or no entry, is never rerun. Give the reason either way:

```json
{"shop-ops": {"rerun": "safe", "why": "its PRs use one branch a day, so a rerun's push is refused"},
 "social": {"rerun": "no", "why": "a direct message has no sent marker"}}
```

## Break-glass

Loops and services that may message you directly, skipping the chief of staff, and why. Keep it to money at risk, production down and security. Each row is a standing exception, so give it a reason you'd defend.

| Who | Why |
|---|---|
| payments-watch | money at risk |
| heartbeat | the watchman: it alerts you on every loop, the chief too |
