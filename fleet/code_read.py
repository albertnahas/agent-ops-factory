#!/usr/bin/env python3
"""Code health, no model: whether a project's loops are making its codebase better (fleet/README.md, "Code health").
Health only, never a Good, a Floor or a Target, and the improver never aims at it: a factory can raise any of these for
free (tiny PRs lift deploy frequency), so they are read, not chased.
  repos: each registry project's GitHub repos, the ones its loops' charters live in that no other project's do; config
  `codebases` ({project: ["owner/name", ...]}) replaces a project's list, [] for none.
  12 weeks, as 7-day windows ending now, newest first, each metric a value a window:
  deploys: PRs merged into the default branch (push to main deploys); `direct`, commits pushed there without a PR.
  lead: hours from a PR's first commit to its merge, median.
  failure: of the PRs merged, those a later commit reverted or fixed within 7 days (revert_read's rule); the newest window
  is pending (null), as its 7 days haven't passed.
  restore: hours from an incident's start to its end, median, from the project's `incidents` command in config, which
  prints a JSON list of {"opened_at", "resolved_at"}; a project with none isn't measured (null), never 0.
  hotspots: the files the default branch changed most in 90 days, counted by commit, each with how many of those changes
  belonged to a PR that was later reverted or fixed.
  factory, over the last 28 days: first-pass A (merged PRs whose first `**Grade: X**` comment was an A, of those graded),
  open founder PRs and the oldest one's age, CI on main (merge commits whose checks passed, of those with checks), the
  project's loop cost per merged PR (runs.jsonl), and the share of merges a scheduled loop opened: a PR opened during a
  logged run of one of the project's loops. Loops that log no run (cloud routines) aren't seen, so it is a floor; the rest
  are sessions you started. A project with no logged runs or costs shows neither, never 0.
Reads one paged GitHub search per repo and the repo's local checkout (git log of origin's default branch), found under
waiting.github.memo_roots. --record appends one line a day to the code ledger (config key `code`), which the builder
reads; a day already recorded isn't read again. Tests only: CODE_FIXTURE, a JSON file {"prs": {repo: [rows]}, "open":
{repo: [rows]}, "commits": {repo: [{"sha", "date", "message", "files"}]}}, replaces GitHub and git."""
import datetime as dt, json, os, re, statistics, subprocess, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, GH, REPO, checkouts, clock, fetched, finite, git, jsonl, origin
from revert_read import at, undone

WEEKS, HOT_DAYS, RECENT = 12, 90, 28
fixture = json.loads(Path(os.environ["CODE_FIXTURE"]).read_text()) if "CODE_FIXTURE" in os.environ else None
GRADE = re.compile(r"^\s*\*\*Grade:\s*([ABCX])\b")
SQUASH = re.compile(r"\(#(\d+)\)\s*$")
QUERY = """query($q: String!, $x: String!, $endCursor: String) {
  x: search(query: $x, type: ISSUE, first: 50) { nodes { ... on PullRequest { number createdAt } } }
  search(query: $q, type: ISSUE, first: 50, after: $endCursor) { pageInfo { hasNextPage endCursor } nodes { ... on PullRequest {
    number createdAt mergedAt baseRefName
    commits(first: 1) { nodes { commit { authoredDate } } }
    mergeCommit { oid statusCheckRollup { state } }
    comments(first: 30) { nodes { body } } } } } }"""

def repos(rows):
    """{project: [owner/name]}: the repos each project's charters live in, less those shared with another project, then config `code`."""
    seen = {}
    for r in rows:
        m = REPO.match(r.get("charter") or "")
        if m and r.get("project"): seen.setdefault(m.group(1), set()).add(r["project"])
    out = {}
    for repo, ps in sorted(seen.items()):
        if len(ps) == 1: out.setdefault(next(iter(ps)), []).append(repo)
    return {**out, **C.get("codebases", {})}

def prs(repo, since):
    """Its PRs merged since `since`, and its open founder PRs."""
    if fixture is not None: return fixture["prs"].get(repo, []), fixture["open"].get(repo, [])
    label = (C["waiting"].get("github") or {}).get("label", "founder")
    pages = json.loads(subprocess.run([GH, "api", "graphql", "--paginate", "--slurp", "-f", f"query={QUERY}",
                                       "-f", f"q=repo:{repo} is:pr is:merged merged:>={since.date()}",
                                       "-f", f"x=repo:{repo} is:pr is:open label:{label}"],
                                      capture_output=True, text=True, check=True, timeout=180).stdout)
    merged = [p for page in pages for p in page["data"]["search"]["nodes"] if p]
    return merged, [p for p in pages[0]["data"]["x"]["nodes"] if p] if pages else []

def commits(repo, since):
    """The default branch's commits since `since`, first parent only, as {"sha", "date", "message", "files"}, and its name."""
    if fixture is not None: return fixture["commits"].get(repo, []), "main"
    top = next((str(t) for t in checkouts((C["waiting"].get("github") or {}).get("owner"), tuple((C["waiting"].get("github") or {}).get("memo_roots", ()))).get(repo.split("/", 1)[1], [])
                if origin(str(t)) and origin(str(t))[0].lower() == repo.lower()), None)
    if not top: return None, None
    fetched(top)
    ref = origin(top)[1]
    out = []
    for c in git(top, "log", ref, f"--since={since.isoformat()}", "--first-parent", "--diff-merges=first-parent", "--name-only",
                 "--format=%x1e%H%x1f%cI%x1f%B%x1f").split("\x1e")[1:]:
        sha, date, message, files = c.split("\x1f")
        out.append({"sha": sha, "date": date, "message": message.strip(), "files": [f for f in files.split("\n") if f]})
    return out, ref.split("/", 1)[1]

median = lambda xs: round(statistics.median(xs), 3) if xs else None  # hours, to the second or so
share = lambda n, of: round(n / of, 3) if of else None

def runs(rows, now):
    """{project: [(start, end, cost or None)]}, its loops' ledger runs of the last 12 weeks, in local time."""
    of, out = {r["loop"]: r.get("project") for r in rows}, {}
    for r in jsonl(C["ledger"]):
        secs = finite(r.get("secs"))
        if secs is None or of.get(r.get("loop")) is None: continue
        try: end = dt.datetime.fromisoformat(r["date"]).astimezone()
        except (TypeError, ValueError): continue
        if end >= now - dt.timedelta(weeks=WEEKS):
            out.setdefault(of[r["loop"]], []).append((end - dt.timedelta(seconds=secs), end, finite(r.get("cost"))))
    return out

def restore(cmd):
    """Hours from start to end of each incident the command lists, or None with no command."""
    if not cmd: return None
    rows = json.loads(subprocess.run(cmd, shell=True, capture_output=True, text=True, check=True, timeout=60).stdout)
    return [(at(i["opened_at"]), (at(i["resolved_at"]) - at(i["opened_at"])).total_seconds() / 3600) for i in rows if i.get("resolved_at")]

def read_repo(repo, project, now, ran, incidents):
    since = now - dt.timedelta(weeks=WEEKS)
    merged, open_x = prs(repo, since)
    history, branch = commits(repo, now - dt.timedelta(days=HOT_DAYS))
    merged = [p for p in merged if p.get("mergedAt") and (branch is None or p["baseRefName"] == branch)]
    oids = {(p.get("mergeCommit") or {}).get("oid") for p in merged}
    windows = [(now - dt.timedelta(weeks=w + 1), now - dt.timedelta(weeks=w)) for w in range(WEEKS)]
    within = lambda t, w: windows[w][0] < t <= windows[w][1]
    bad = {}
    for p in merged if history is not None else ():
        u = undone(p["number"], at(p["mergedAt"]), history)
        if u: bad[p["number"]] = u[0]
    by_loop = lambda p: any(s <= at(p["createdAt"]) <= e for s, e, _ in ran)
    out = {"project": project, "branch": branch, "git": history is not None, "deploys": [], "direct": [], "lead": [], "failure": [], "restore": []}
    for w in range(WEEKS):
        ps = [p for p in merged if within(at(p["mergedAt"]), w)]
        out["deploys"].append(len(ps))
        out["direct"].append(None if history is None else sum(within(at(c["date"]), w) and c["sha"] not in oids and not SQUASH.search(c["message"].split("\n", 1)[0]) for c in history))
        out["lead"].append(median([(at(p["mergedAt"]) - at(p["commits"]["nodes"][0]["commit"]["authoredDate"])).total_seconds() / 3600 for p in ps if p["commits"]["nodes"]]))
        out["failure"].append(None if w == 0 or history is None else share(sum(p["number"] in bad for p in ps), len(ps)))
        out["restore"].append(None if incidents is None else median([h for t, h in incidents if within(t, w)]))
    recent = [p for p in merged if at(p["mergedAt"]) > now - dt.timedelta(days=RECENT)]
    firsts = [g.group(1) for p in recent for g in [next((GRADE.match(c["body"]) for c in p["comments"]["nodes"] if GRADE.match(c["body"])), None)] if g]
    states = [s for p in recent for s in [((p.get("mergeCommit") or {}).get("statusCheckRollup") or {}).get("state")] if s and s not in ("PENDING", "EXPECTED")]
    aged = sorted((now - at(p["createdAt"])).days for p in open_x)
    settled = [p for p in merged if now - dt.timedelta(days=RECENT + 7) < at(p["mergedAt"]) <= now - dt.timedelta(days=7)]
    hot = {}
    for c in history or ():
        n = SQUASH.search(c["message"].split("\n", 1)[0])
        for f in c["files"]:
            h = hot.setdefault(f, [0, 0]); h[0] += 1; h[1] += bool(n and int(n.group(1)) in bad)
    out.update({
        "now": {"deploys": round(sum(out["deploys"][:4]) / 4, 1), "direct": None if history is None else round(sum(out["direct"][:4]) / 4, 1),
                "lead": median([(at(p["mergedAt"]) - at(p["commits"]["nodes"][0]["commit"]["authoredDate"])).total_seconds() / 3600 for p in recent if p["commits"]["nodes"]]),
                "failure": None if history is None else share(sum(p["number"] in bad for p in settled), len(settled)),
                "restore": None if incidents is None else median([h for t, h in incidents if t > now - dt.timedelta(weeks=WEEKS)]),
                "incidents": None if incidents is None else sum(t > now - dt.timedelta(weeks=WEEKS) for t, _ in incidents)},
        "factory": {"merged": len(recent), "graded": len(firsts), "first_a": share(firsts.count("A"), len(firsts)),
                    "open_x": len(aged), "oldest_x_days": aged[-1] if aged else None,
                    "ci": share(states.count("SUCCESS"), len(states)), "ci_of": len(states),
                    "by_loop": share(sum(map(by_loop, recent)), len(recent)) if ran else None},
        "undone": [{"pr": n, "kind": k} for n, k in sorted(bad.items())],
        "hotspots": [{"path": f, "changes": h[0], "undone": h[1]} for f, h in sorted(hot.items(), key=lambda x: (-x[1][0], x[0]))[:10]]})
    return out

def read(rows, now):
    now = now.astimezone()
    ran, out = runs(rows, now), {}
    for project, rs in sorted(repos(rows).items()):
        cmd = (C.get("incidents") or {}).get(project)
        try: incidents = restore(cmd)
        except (subprocess.SubprocessError, ValueError, KeyError, TypeError) as e:
            incidents = None; print(f"code_read: {project} incidents: {e}", file=sys.stderr)
        project_runs = ran.get(project, [])
        for repo in rs:
            out[repo] = read_repo(repo, project, now, project_runs, incidents)
        costs = [c for s, e, c in project_runs if e > now - dt.timedelta(days=RECENT) and c is not None]
        n = sum(out[r]["factory"]["merged"] for r in rs)
        for repo in rs: out[repo]["factory"]["cost_per_merge"] = round(sum(costs) / n, 2) if n and costs else None
    return {"date": now.date().isoformat(), "repos": out}

def daily(rows, now):
    """Today's reading from the ledger, else read and record it. A failed read keeps the latest recorded day."""
    old = [r for r in jsonl(C["code"]) if isinstance(r.get("repos"), dict)]
    if old and old[-1].get("date") == now.date().isoformat(): return old[-1]
    try: res = read(rows, now)
    except (subprocess.SubprocessError, OSError, ValueError, KeyError, TypeError) as e:
        print(f"code_read: {e}", file=sys.stderr); return old[-1] if old else None
    with C["code"].open("a") as f: f.write(json.dumps(res) + "\n")
    return res

if __name__ == "__main__":
    rows = json.loads((C["out"] / "loops.json").read_text())["rows"]
    res = daily(rows, clock()) if "--record" in sys.argv else read(rows, clock())
    if "--json" in sys.argv: print(json.dumps(res))
    else:
        for repo, r in res["repos"].items():
            n = r["now"]
            print(f"{repo} ({r['project']}): {n['deploys']} merges a week, lead {n['lead']}h, failure {n['failure']}, restore {n['restore']}")
