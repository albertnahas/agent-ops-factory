# Loop registry

Every scheduled loop you run, one row each. `fleet/fleet.py` reads the two tables below by their headings, so keep the column names. A loop that isn't here doesn't exist as far as the fleet is concerned, and the dashboard shows any running job with no row as Unregistered.

- **Loop** is the name it logs under (`OPS_LOOP`); for a cloud routine that doesn't log, the routine's name. Letters, digits, `_`, `.` and `-` only, unique ignoring case, and never `you` or `nobody`. A check script at `<checks>/<Loop>.py` is run by the builder when the loop writes no ledger line.
- **Job** is what triggers it: a launchd label, `cron:<script name>` (a crontab line), `routine:<name>` (Claude Code cloud routine) or `task:<id>` (desktop-app scheduled task).
- **Schedule** is for people. A cron in backticks overrides the job's own trigger, for runners that skip some fires. In an override, a day of month and a weekday must both match (`0 8 1-7 * 1` is the first Monday); crontab itself fires on either.
- **Read by** is who reads its output after its check passes: other loops by name, `heartbeat`, or `you`, comma-separated. Each is a loop or service with a row here, or `you`; a loop with a Supervisor loop leaves `you` out, as its supervisor reads it. `docs/LOOP_CATALOG.md` says who usually does for each kind of loop.
- **Supervisor** (optional) is the loop that writes this loop's Orders (`docs/orders/<name>.md`). One per loop at most, and one loop can supervise many. Leave it blank for none.
- **Escalates to** (optional) is where the loop sends anything that needs a person: a loop, or `you`. Blank means its project's manager, else the chief of staff, else you. Fill it only to override that.
- **Role** (optional) is `chief` for your chief of staff, the one loop that may message you (`master` is read as `chief`), or `manager` for the loop that takes its project's escalations (one per project). Once a loop is the chief of staff, `fleet.py --check` fails on any other loop that escalates to you, unless it's in the Break-glass table.
- **Improver** (optional) is `on` to let the fleet's improver (`improver/IMPROVER.md`) change how this loop works; blank means it never does. `fleet.py --check` fails on any other value.
- **Moves** (optional) is the input from its project's brief that the loop exists to move, by the name the brief gives it. Blank is fine: a loop that keeps things running (support, incidents, the heartbeat) moves none. An input no loop moves is an Order for the project's supervisor, not a new loop.
- **Handle** (optional) is the loop's name for people and other tools: one lowercase word, unique, and rare enough that grepping messages and reports finds only this loop. It is an alias, so Read by, Supervisor and Escalates to may use it, and the dashboard shows it only in the loop's drawer, as a small grey @handle beside its name; everywhere else the loop goes by its own name. A loop may keep its own one-word name as its handle. `fleet.py --check` fails on a handle that is malformed or already a loop's, service's, job's or another handle's name.
- **Avatar** (optional) is the kit its face on the dashboard wears: `chief`, `manager`, `support`, `scout`, `medic`, `writer`, `builder` or `analyst`, and optionally a look from 1 to 999 after it (`writer 42`) that changes the face's skin and the colour of its gear. Blank means its Role's kit, else one its name picks; the body's colour comes from its project.
- **Name** (optional) is what people call the loop on the dashboard: up to 32 letters, digits, spaces and `. _ ' -`, and no other loop's. Blank means its Loop less any reverse-domain prefix. The Loop never changes, because its history, checks and readers hang off it.
- The dashboard's **Rename or new face**, in each loop's drawer, sets Name, Handle and Avatar for you: Shuffle draws a new kit and look, and Save leaves a change that fleet-sync writes into this file (`fleet/SYNC.md`, Apply), carrying a new handle into every Read by, Supervisor and Escalates to that named the old one. A change that would clash with another loop is dropped, and the drawer says so.
- **Charter** is a backticked path to the loop's charter, which the dashboard links to, with the Orders and latest report the charter names (`fleet/README.md`, "What defines a loop"). Words alone link nothing.
- **Project** groups the dashboard; leave it empty for loops that serve no one project (they show under General, with any project `fleet.json` lists under `general`).

## Registry

| Loop | Project | Runtime | Job | Schedule | Charter | Outcome check | Read by | Supervisor | Escalates to | Role | Improver | Moves | Handle | Avatar | Name |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| myapp-daily-ops | MyApp | cloud | routine:myapp-daily-ops | daily 06:00 | `myapp/docs/AGENT_LOOP.md` | report PR for today (`checks/myapp-daily-ops.py`) | you |  |  |  | on |  | opsy | manager 7 | Daily ops |
| myapp-smoke | MyApp | mac | com.me.myapp-smoke | daily 05:30 | `myapp/e2e/` | the tests | heartbeat, myapp-daily-ops | myapp-daily-ops |  |  |  |
| heartbeat |  | mac | com.me.heartbeat | daily 09:30 | `bin/heartbeat.py` | its own liveness line | you |  |  |  |  |
| chief |  | mac | com.me.chief | daily 08:00 | `CHIEF.md` | queue is valid (`checks/chief.py`) | you |  |  | chief |  |

## Services

Daemons, dashboards and model-free jobs: they run with no model, so they have no charter, readers or improver. Name one as it logs to the ledger and its checks still count.

| Service | Job | What it is |
|---|---|---|
| Fleet dashboard build | com.me.fleet-build | rebuilds `fleet/dashboard.html` every 30 minutes, no model |
| payments-watch | com.me.payments-watch | hourly script: disputes and refunds |

## Break-glass

Loops and services that may message you directly, skipping the chief of staff, and why. Keep it to money at risk, production down and security. Each row is a standing exception, so give it a reason you'd defend.

| Who | Why |
|---|---|
| payments-watch | money at risk |
