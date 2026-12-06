#!/usr/bin/env python3
"""Revert rate, no model: of the PRs a grader passed and merged, how many needed undoing or fixing within 7 days. A grade
judges a PR at merge time; this reads afterwards whether the grade held (fleet/README.md, "Revert rate").
  cohort: the PRs merged Monday to Sunday of the week before last, in local time, with any `grade:` label, across the
  owner's repos (config waiting.github.owner). The week before last, so every merge's 7 days have passed.
  reverted: a commit on the repo's default branch within 7 days of the merge whose subject starts with "revert" and whose
  message names the PR (`#N`), as GitHub's Revert button and `git revert` of a squash merge both write.
  fixed: such a commit whose subject has the word "fix" (or fixes, fixed) instead. A fix that doesn't name the PR isn't seen, so the rate is a floor.
  A PR's own squash commit (subject ending `(#N)`) never counts against it.
Prints one line a repo, or with --json {"week", "repos": {repo: {"merged", "reverted", "fixed", "rate", "prs"}}, "total"}.
With --record it also appends that JSON once a week to the reverts ledger (config key `reverts`), which the dashboard reads;
a week already recorded isn't read again, and prints only {"week", "recorded": false}.
Tests only: REVERTS_FIXTURE, a JSON file {"merged": [search rows], "commits": {repo: [commit rows]}}, replaces GitHub."""
import datetime as dt, json, os, re, subprocess, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, GH, clock, jsonl

DAYS = dt.timedelta(days=7)
fixture = json.loads(Path(os.environ["REVERTS_FIXTURE"]).read_text()) if "REVERTS_FIXTURE" in os.environ else None
gh = lambda *a: json.loads(subprocess.run([GH, *a], capture_output=True, text=True, check=True, timeout=60).stdout)
at = lambda s: dt.datetime.fromisoformat(s.replace("Z", "+00:00"))

def merged(owner, start, end):
    """The graded PRs merged in [start, end): one search per grade letter, since a search can't OR labels."""
    if fixture is not None: return fixture["merged"]
    span = f"{start.date() - dt.timedelta(days=1)}..{end.date()}"  # a day wider each side, in UTC dates; read() keeps the local week
    rows = {}
    for grade in "ABX":
        for p in gh("search", "prs", "--owner", owner, "--merged-at", span, "--label", f"grade:{grade}", "--limit", "1000",
                    "--json", "repository,number,title,closedAt"):
            rows[(p["repository"]["nameWithOwner"], p["number"])] = p
    return list(rows.values())

def commits(repo, since, until):
    """The default branch's commits in [since, until] as {"sha", "date", "message"}."""
    if fixture is not None: return fixture["commits"].get(repo, [])
    pages = gh("api", "--paginate", "--slurp", f"repos/{repo}/commits?since={since.isoformat()}&until={until.isoformat()}&per_page=100")
    return [{"sha": c["sha"], "date": c["commit"]["committer"]["date"], "message": c["commit"]["message"]} for page in pages for c in page]

def undone(n, t, later):
    """("reverted" or "fixed", sha) of the first commit in `later` that undid PR #n merged at t, else None."""
    for c in later:
        subject = c["message"].split("\n", 1)[0]
        if not t < at(c["date"]) <= t + DAYS or subject.rstrip().endswith(f"(#{n})") or not re.search(rf"#{n}\b", c["message"]): continue
        kind = "reverted" if subject.lower().startswith("revert") else "fixed" if re.search(r"\bfix", subject, re.I) else None
        if kind: return kind, c["sha"]
    return None

week = lambda now: now.date() - dt.timedelta(days=now.weekday() + 14)  # Monday of the week before last

def read(now):
    monday = week(now)
    start = dt.datetime.combine(monday, dt.time()).astimezone()
    end = start + DAYS
    owner = (C["waiting"].get("github") or {}).get("owner")
    if not owner: sys.exit("revert_read: set waiting.github.owner in fleet.json, the owner whose repos it reads")
    prs, repos = [p for p in merged(owner, start, end) if start <= at(p["closedAt"]) < end], {}
    for repo in sorted({p["repository"]["nameWithOwner"] for p in prs}):
        later = commits(repo, start, end + DAYS)
        out = {"merged": 0, "reverted": 0, "fixed": 0, "prs": []}
        for p in (p for p in prs if p["repository"]["nameWithOwner"] == repo):
            n, t = p["number"], at(p["closedAt"])
            out["merged"] += 1
            u = undone(n, t, later)
            if u:
                out[u[0]] += 1
                out["prs"].append({"pr": n, "title": p["title"], u[0]: u[1][:7]})
        out["rate"] = round((out["reverted"] + out["fixed"]) / out["merged"], 3)
        repos[repo.split("/", 1)[1]] = out
    n = sum(r["merged"] for r in repos.values())
    bad = sum(r["reverted"] + r["fixed"] for r in repos.values())
    return {"week": monday.isoformat(), "repos": repos,
            "total": {"merged": n, "reverted": sum(r["reverted"] for r in repos.values()), "fixed": sum(r["fixed"] for r in repos.values()),
                      "rate": round(bad / n, 3) if n else None}}

if __name__ == "__main__":
    if "--record" in sys.argv and any(r.get("week") == week(clock()).isoformat() for r in jsonl(C["reverts"])):
        print(json.dumps({"week": week(clock()).isoformat(), "recorded": False})); sys.exit()
    res = read(clock())
    if "--record" in sys.argv:
        with C["reverts"].open("a") as f: f.write(json.dumps(res) + "\n")
        res["recorded"] = True
    if "--json" in sys.argv: print(json.dumps(res))
    else:
        for repo, r in res["repos"].items(): print(f"{repo}: {r['reverted']} reverted, {r['fixed']} fixed of {r['merged']} graded merges")
        t = res["total"]
        print(f"week of {res['week']}: {t['reverted'] + t['fixed']} of {t['merged']} ({t['rate']})")
