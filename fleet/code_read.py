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
  prints a JSON list of {"opened_at", "resolved_at"} (a time with no zone is UTC); an incident still open counts as one
  but has no restore yet. A project with no command isn't measured (null), never 0.
  hotspots: the files the default branch changed most in 90 days, counted by commit, each with how many of those changes
  belonged to a PR that was later reverted or fixed.
  factory, over the last 28 days: first-pass A (merged PRs whose first `**Grade: X**` comment was an A, of those graded),
  open founder PRs and the oldest one's age, CI on main (merge commits whose checks passed, of those with checks), the
  project's loop cost per merged PR (runs.jsonl; none logged shows none, never 0), and loops vs sessions: the share of
  merges whose head branch starts with the `Branch` prefix of a loop in the registry scoped to the repo's project or
  General (a loop with no project counts in every repo). Every other merge is a session's, and the branch prefixes those
  used are listed, so a loop with no Branch cell yet shows up there. With no such Branch cell at all, none.
Reads one paged GitHub search per repo and the repo's local checkout (git log of origin's default branch), found under
waiting.github.memo_roots. A repo that fails to read keeps its last reading, with its own `as_of`. --record appends one
line a day to the code ledger (config key `code`), which the builder reads; a day already recorded isn't read again. Tests only: CODE_FIXTURE, a JSON file {"prs": {repo: [rows]}, "open":
{repo: [rows]}, "commits": {repo: [{"sha", "date", "message", "files"}]}, "fail": [repo]}, replaces GitHub and git: a repo
with no commits there has no checkout, and one in `fail` fails to read."""
import datetime as dt, json, os, re, statistics, subprocess, sys
from collections import Counter
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, GH, REPO, checkouts, clock, fetched, finite, jsonl, norm, origin
from revert_read import at, undone

WEEKS, HOT_DAYS, RECENT = 12, 90, 28
fixture = json.loads(Path(os.environ["CODE_FIXTURE"]).read_text()) if "CODE_FIXTURE" in os.environ else None
GRADE = re.compile(r"^\s*\*\*Grade:\s*([ABCX])\b")
SQUASH = re.compile(r"\(#(\d+)\)\s*$")
QUERY = """query($q: String!, $x: String!, $endCursor: String) {
  x: search(query: $x, type: ISSUE, first: 50) { nodes { ... on PullRequest { number createdAt } } }
  search(query: $q, type: ISSUE, first: 50, after: $endCursor) { pageInfo { hasNextPage endCursor } nodes { ... on PullRequest {
    number createdAt mergedAt baseRefName headRefName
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
    if fixture is not None:
        if repo in fixture.get("fail", ()): raise subprocess.CalledProcessError(1, "gh")
        return fixture["prs"].get(repo, []), fixture["open"].get(repo, [])
    label = (C["waiting"].get("github") or {}).get("label", "founder")
    pages = json.loads(subprocess.run([GH, "api", "graphql", "--paginate", "--slurp", "-f", f"query={QUERY}",
                                       "-f", f"q=repo:{repo} is:pr is:merged merged:>={since.date()}",
                                       "-f", f"x=repo:{repo} is:pr is:open label:{label}"],
                                      capture_output=True, text=True, check=True, timeout=180).stdout)
    merged = [p for page in pages for p in page["data"]["search"]["nodes"] if p]
    return merged, [p for p in pages[0]["data"]["x"]["nodes"] if p] if pages else []

def commits(repo, since):
    """The default branch's commits since `since`, first parent only, as {"sha", "date", "message", "files"}, and its name."""
    if fixture is not None: return (fixture["commits"][repo], "main") if repo in fixture["commits"] else (None, None)
    top = next((str(t) for t in checkouts((C["waiting"].get("github") or {}).get("owner"), tuple((C["waiting"].get("github") or {}).get("memo_roots", ()))).get(repo.split("/", 1)[1], [])
                if origin(str(t)) and origin(str(t))[0].lower() == repo.lower()), None)
    if not top: return None, None
    fetched(top)
    ref = origin(top)[1]
    log = subprocess.run(["git", "-C", top, "log", ref, f"--since={since.isoformat()}", "--first-parent", "--diff-merges=first-parent", "--name-only",
                          "--format=%x1e%H%x1f%cI%x1f%B%x1f"], capture_output=True, text=True)
    if log.returncode: return None, None  # a ref that isn't there reads as no checkout, never as an empty branch
    out = []
    for c in log.stdout.split("\x1e")[1:]:
        sha, date, message, files = c.split("\x1f")
        out.append({"sha": sha, "date": date, "message": message.strip(), "files": [f for f in files.split("\n") if f]})
    return out, ref.split("/", 1)[1]

median = lambda xs: round(statistics.median(xs), 3) if xs else None  # hours, to the second or so
share = lambda n, of: round(n / of, 3) if of else None

def spend(rows, now):
    """{project: [cost]}: the Claude cost its loops logged in the last 28 days."""
    of, out = {r["loop"]: r.get("project") for r in rows}, {}
    for r in jsonl(C["ledger"]):
        cost = finite(r.get("cost"))
        if cost is None or of.get(r.get("loop")) is None: continue
        try: end = dt.datetime.fromisoformat(r["date"]).astimezone()
        except (TypeError, ValueError): continue
        if end > now - dt.timedelta(days=RECENT): out.setdefault(of[r["loop"]], []).append(cost)
    return out

def stamp(s):
    t = at(s.replace(" ", "T", 1))
    return t if t.tzinfo else t.replace(tzinfo=dt.timezone.utc)

def restore(cmd):
    """(start, hours to its end or None while open) of each incident the command lists, or None with no command."""
    if not cmd: return None
    rows = json.loads(subprocess.run(cmd, shell=True, capture_output=True, text=True, check=True, timeout=60).stdout)
    return [(stamp(i["opened_at"]), i.get("resolved_at") and (stamp(i["resolved_at"]) - stamp(i["opened_at"])).total_seconds() / 3600) for i in rows]

def head(branch):
    """A head branch's prefix, as a loop would own it: up to its first / (else -)."""
    return branch.split("/", 1)[0] + "/" if "/" in branch else branch.split("-", 1)[0] + "-"

def sessions(heads, top=8):
    """The prefixes sessions branched from, most first: `fix/ 12, feat/ 9 and 4 more`."""
    ranked = sorted(heads.items(), key=lambda x: (-x[1], x[0]))
    return ", ".join(f"{k} {n}" for k, n in ranked[:top]) + (f" and {len(ranked) - top} more" if len(ranked) > top else "") or None

def read_repo(repo, project, now, prefixes, incidents):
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
    by_loop = lambda p: p.get("headRefName", "").startswith(prefixes)
    out = {"project": project, "branch": branch, "git": history is not None, "deploys": [], "direct": [], "lead": [], "failure": [], "restore": []}
    for w in range(WEEKS):
        ps = [p for p in merged if within(at(p["mergedAt"]), w)]
        out["deploys"].append(len(ps))
        out["direct"].append(None if history is None else sum(within(at(c["date"]), w) and c["sha"] not in oids and not SQUASH.search(c["message"].split("\n", 1)[0]) for c in history))
        out["lead"].append(median([(at(p["mergedAt"]) - at(p["commits"]["nodes"][0]["commit"]["authoredDate"])).total_seconds() / 3600 for p in ps if p["commits"]["nodes"]]))
        out["failure"].append(None if w == 0 or history is None else share(sum(p["number"] in bad for p in ps), len(ps)))
        out["restore"].append(None if incidents is None else median([h for t, h in incidents if h is not None and within(t, w)]))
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
                "restore": None if incidents is None else median([h for t, h in incidents if h is not None and t > now - dt.timedelta(weeks=WEEKS)]),
                "incidents": None if incidents is None else sum(t > now - dt.timedelta(weeks=WEEKS) for t, _ in incidents),
                "open_incidents": None if incidents is None else sum(h is None for _, h in incidents)},
        "factory": {"merged": len(recent), "graded": len(firsts), "first_a": share(firsts.count("A"), len(firsts)),
                    "open_x": len(aged), "oldest_x_days": aged[-1] if aged else None,
                    "ci": share(states.count("SUCCESS"), len(states)), "ci_of": len(states),
                    "by_loop": share(sum(map(by_loop, recent)), len(recent)) if prefixes else None,
                    "sessions": sessions(Counter(head(p.get("headRefName", "")) for p in recent if not by_loop(p)))},
        "undone": [{"pr": n, "kind": k} for n, k in sorted(bad.items())],
        "hotspots": [{"path": f, "changes": h[0], "undone": h[1]} for f, h in sorted(hot.items(), key=lambda x: (-x[1][0], x[0]))[:10]],
        "as_of": now.date().isoformat()})
    return out

def read(rows, now, before=None):
    """Every project repo's reading; a repo that fails keeps its reading in `before` (the last recorded day), if any."""
    now = now.astimezone()
    spent, out = spend(rows, now), {}
    prefixes = lambda project: tuple(dict.fromkeys(b.strip() for r in rows if norm(r.get("scope") or "General") in (norm(project), "general")
                                                   for b in (r.get("branch") or "").split(",") if b.strip()))
    for project, rs in sorted(repos(rows).items()):
        cmd = (C.get("incidents") or {}).get(project)
        try: incidents = restore(cmd)
        except (subprocess.SubprocessError, OSError, ValueError, KeyError, TypeError, AttributeError) as e:
            incidents = None; print(f"code_read: {project} incidents: {e}", file=sys.stderr)
        for repo in rs:
            try: out[repo] = read_repo(repo, project, now, prefixes(project), incidents)
            except (subprocess.SubprocessError, OSError, ValueError, KeyError, TypeError, IndexError) as e:
                print(f"code_read: {repo}: {e}", file=sys.stderr)
                if (before or {}).get(repo): out[repo] = before[repo]
        costs = spent.get(project, [])
        n = sum(out[r]["factory"]["merged"] for r in rs if r in out)
        for repo in (r for r in rs if r in out and out[r].get("as_of") == now.date().isoformat()):
            out[repo]["factory"]["cost_per_merge"] = round(sum(costs) / n, 2) if n and costs else None
    return {"date": now.date().isoformat(), "repos": out}

def daily(rows, now):
    """Today's reading from the ledger, else read and record it."""
    old = [r for r in jsonl(C["code"]) if isinstance(r.get("repos"), dict)]
    if old and old[-1].get("date") == now.date().isoformat(): return old[-1]
    res = read(rows, now, old[-1]["repos"] if old else None)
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
