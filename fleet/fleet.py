#!/usr/bin/env python3
"""Fleet builder, no model. Reads $AGENT_OPS_DIR/fleet.json and writes <out>/loops.json (every scheduled loop, service and
one-off job with its health), <out>/waiting.json (everything waiting on you), <out>/talk.json (what loops tell each
other and you), <out>/dashboard.html (all three, drawn) and <out>/running.js (who runs now, which --running rewrites alone).
Sources: the registry file, launchd plists, your crontab, the run ledger, <out>/cloud.json (Claude routines and
desktop tasks, written by the claude.ai sync in fleet/SYNC.md), and optionally a queue file, GitHub PRs and decision memos.
fleet/README.md says how each status is decided."""
import bisect, datetime as dt, fcntl, functools, glob, hashlib, json, math, os, plistlib, re, shlex, shutil, statistics, subprocess, sys, time, urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OPS = Path(os.environ.get("AGENT_OPS_DIR", Path.home() / ".agent-ops")).expanduser()
CONFIG = Path(os.environ.get("FLEET_CONFIG", OPS / "fleet.json")).expanduser()
WINDOW = 30  # days for pass rate and cost
STALE_SNAPSHOT_H = 36

def load_config():
    cfg = json.loads(CONFIG.read_text()) if CONFIG.exists() else {}
    home = Path(cfg.get("home", OPS)).expanduser()
    path = lambda key, default: Path(cfg.get(key, home / default)).expanduser()
    return {**cfg, "home": home, "registry": path("registry", "REGISTRY.md"), "ledger": path("ledger", "runs.jsonl"),
            "checks": path("checks", "checks"), "out": path("out", "fleet"),
            "launch_agents": path("launch_agents", Path.home() / "Library/LaunchAgents"),
            "tasks": path("tasks", Path.home() / ".claude/scheduled-tasks"),
            "jobs": cfg.get("jobs") and Path(cfg["jobs"]).expanduser(),
            "kit": Path(cfg.get("kit", os.environ.get("AGENT_OPS_KIT", Path.home() / ".agent-ops/kit"))).expanduser(),
            "improvements": path("improvements", "improvements.jsonl"), "kpi": path("kpi", "kpi.jsonl"), "goods": path("goods", "goods.jsonl"),
            "quality": path("quality", "quality.jsonl"),
            "reruns": path("reruns", "reruns.json"),
            "achievements": path("achievements", "achievements.jsonl"), "levels": path("levels", "levels.jsonl"),
            "signal": path("signal", "signal.jsonl"), "reverts": path("reverts", "reverts.jsonl"), "code": path("code", "code.jsonl"),
            "eval": path("eval", "eval/result.json"),
            "refresh": cfg.get("refresh", "Rebuilt by fleet.py"), "waiting": cfg.get("waiting", {}), "talk": cfg.get("talk", {})}

C = load_config()
sys.modules.setdefault("fleet", sys.modules[__name__])  # so a reader this build imports (code_read) shares its config and caches
GH = shutil.which("gh") or next((p for p in ("/opt/homebrew/bin/gh", "/usr/local/bin/gh") if Path(p).exists()), None)

clock = lambda: when(os.environ.get("FLEET_NOW")) or dt.datetime.now().replace(microsecond=0)  # FLEET_NOW replays a past time

def failed(r):
    """A Claude run that failed. A crash still says subtype success; exit and is_error are the truth."""
    return bool(r.get("subtype") != "success" or r.get("exit") or r.get("is_error"))

norm = lambda s: re.sub(r"[^a-z0-9]", "", (s or "").lower())
# Every source is read once, here at its edge: text with bad bytes replaced and split on \n only (U+2028 is text), names
# as strings, timestamps parsed, and anything else unusable left out, so one odd line never stops the build.
lines = lambda f: f.read_text(encoding="utf-8-sig", errors="replace").split("\n") if os.path.isfile(f) else []
name = lambda v: str(v) if isinstance(v, (str, int, float)) and str(v).strip() else None

def when(s):
    """A timestamp as naive local time to the second, or None. Takes Z, offsets and any fraction, as python 3.9 doesn't."""
    if not isinstance(s, str): return None
    s = re.sub(r"\.(\d+)", lambda m: "." + m.group(1)[:6].ljust(6, "0"), s.strip())
    s = re.sub(r"([+-]\d\d)(\d\d)$", r"\1:\2", re.sub(r"Z$", "+00:00", s))  # date's %z: +0100
    try: t = dt.datetime.fromisoformat(s); return (t.astimezone().replace(tzinfo=None) if t.tzinfo else t).replace(microsecond=0)
    except (ValueError, OverflowError): return None  # not a time, or a "never" like 9999-12-31Z

def finite(v):
    """A finite number, else None."""
    try: return v if isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) else None
    except OverflowError: return None  # an int too big for a float

def money(v):
    """A cost as a finite number, else 0."""
    return finite(v) or 0

def check_of(loop):
    """checks/<loop>.py when the name is a plain file name and the file is there (a name too long for one is no file)."""
    f = C["checks"] / f"{loop}.py"
    return f if loop == Path(loop).name and os.path.isfile(f) else None

def scoping(registry):
    """name -> (the registry project it names, ignoring case and punctuation, or "", its scope). The scope is that
    project, or General: no project, a project listed under `general` in fleet.json, or nothing a registry row owns.
    Spellings of one project share its first row's."""
    projects = {}
    for r in registry:
        if r.get("Project"): projects.setdefault(norm(r["Project"]), r["Project"])
    general = {norm(g) for g in C.get("general", [])} | {"general"}
    def of(name):
        p = projects.get(norm(name), "")
        return p, p if p and norm(p) not in general else "General"
    return of

def cells(line, outer=True):
    """A table row's cells, split on | (`\\|` is a pipe inside a cell), less the pipes at either end if `outer`."""
    line = re.sub(r"^\||(?<!\\)\|$", "", line.strip()) if outer else line
    return [c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|", line)]

def table(md, heading, *keys):
    """Rows of the first markdown table under `## heading`, as dicts keyed by header, and what's wrong with the rows
    left out: more cells than headers (an unescaped |), a blank key cell, or a first key a row above has in any case (the first counts)."""
    if f"## {heading}" not in md: return [], []
    sec = md.split(f"## {heading}", 1)[1].split("\n## ", 1)[0]
    rows = [l for l in sec.split("\n") if l.startswith("|")]
    if len(rows) < 2: return [], []
    head, out, bad, seen = cells(rows[0]), [], [], set()
    for l in rows[2:]:
        c = cells(l)
        r = dict(zip(head, c + [""] * len(head)))
        wrong = any(c[len(head):]) and f"{len(c)} cells under {len(head)} headers (a | in a cell is \\|)" or \
                next((f"no {k}" for k in keys if not r.get(k)), None) or \
                keys and r[keys[0]].casefold() in seen and f"a row above has this {keys[0]}; the first one counts"
        if wrong: bad.append(f"{heading} row {next(filter(None, c), '')[:60]}: {wrong}")
        else: out.append(r); seen.add(keys and r[keys[0]].casefold())
    return out, bad

# --- schedules: launchd calendar dicts and crons share one form, {Minute, Hour, Day, Month, Weekday} -> sets

NAMES = {n: i for i, n in enumerate(["sun", "mon", "tue", "wed", "thu", "fri", "sat"])} | \
        {n: i + 1 for i, n in enumerate(["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"])}

def cron_spec(expr, both=False):
    """Cron's rule: with both day of month and weekday restricted, either one matching fires. both=True makes it
    both, for registry overrides that describe what a runner really does ("first Monday": `0 8 1-7 * 1`). None for an
    expression cron would reject."""
    expr = re.sub(r"^CRON_TZ=\S+\s+", "", expr.strip())
    num = lambda s: NAMES[s.lower()[:3]] if s[:1].isalpha() else int(s)
    def field(f, lo, hi):
        if f == "*": return None
        out = set()
        for part in f.split(","):
            rng, _, step = part.partition("/")
            a, _, b = rng.partition("-")
            a, b = (lo, hi) if a == "*" else (num(a), num(b) if b else (hi if step else num(a)))
            if not lo <= a <= hi or not lo <= b <= hi: raise ValueError(part)
            if b < a and hi == 7: b += 7  # weekdays wrap: sat-sun
            out |= set(range(a, b + 1, int(step or 1)))
        if not out: raise ValueError(f)
        return out
    try:
        m, h, d, mo, wd = expr.split()[:5]
        return [{"Minute": field(m, 0, 59), "Hour": field(h, 0, 23), "Day": field(d, 1, 31),
                 "Month": field(mo, 1, 12), "Weekday": {w % 7 for w in field(wd, 0, 7)} if wd != "*" else None,
                 "either": not both and d != "*" and wd != "*"}]
    except (ValueError, KeyError): return None

every = lambda n: "hourly" if n == 3600 else f"every {n // 60} min" if n % 60 == 0 else f"every {n} s"  # a StartInterval
RANGES = {"Minute": (0, 59), "Hour": (0, 23), "Day": (1, 31), "Month": (1, 12), "Weekday": (0, 7)}

def plist_spec(cals):
    """StartCalendarInterval dicts as specs; ValueError for one launchd wouldn't run (not a dict, a time not an int in range)."""
    if not all(isinstance(c, dict) and all(type(c[k]) is int and lo <= c[k] <= hi for k, (lo, hi) in RANGES.items() if k in c)
               for c in cals): raise ValueError(cals)
    return [{k: ({c[k] % 7} if k == "Weekday" else {c[k]}) if k in c else None for k in RANGES} for c in cals]

def fires(spec, start, direction, days=70):
    """Scheduled times after (direction 1) or before (-1) start, nearest first. Day and Weekday must both match,
    unless the spec says either (a crontab line restricting both). A missing Minute or Hour is every one."""
    day = start.replace(hour=0, minute=0, second=0, microsecond=0)
    for i in range(days):
        d = day + dt.timedelta(days=i * direction)
        ts = sorted({d.replace(hour=h, minute=m)
                     for s in spec
                     if (s["Month"] is None or d.month in s["Month"])
                     and ((d.day in s["Day"] or d.isoweekday() % 7 in s["Weekday"]) if s.get("either") else
                          (s["Day"] is None or d.day in s["Day"]) and (s["Weekday"] is None or d.isoweekday() % 7 in s["Weekday"]))
                     for h in (s["Hour"] or range(24)) for m in (s["Minute"] or range(60))}, reverse=direction < 0)
        yield from (t for t in ts if (t > start if direction > 0 else t <= start))

def clip(text, n=200):
    """text as one line, cut at the last whole word within n characters, with an ellipsis when it was cut."""
    text = " ".join(text.split())
    return text if len(text) <= n else text[:n].rsplit(" ", 1)[0].rstrip(",;:.") + "…"

def nth(gen, n):
    for i, x in enumerate(gen):
        if i == n: return x

MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()

def cadence(spec):
    """How often a spec fires, in words. Weekly entries: every N min or hourly when evenly spaced, N× daily when every
    weekday has the same times, else N× weekly. Entries pinned to days of the month: monthly, or yearly when limited to
    some months. Months a weekly entry is limited to are named."""
    weekly, dated = [x for x in spec if not x["Day"] or x.get("either")], [x for x in spec if x["Day"]]
    days = {}
    for x in weekly:
        for w in x["Weekday"] or range(7):
            days.setdefault(w, set()).update(h * 60 + m for h in x["Hour"] or range(24) for m in x["Minute"] or range(60))
    every = len(days) == 7 and len({frozenset(d) for d in days.values()}) == 1
    t = sorted(days[0]) if every else []
    gaps = {b - a for a, b in zip(t, t[1:] + [t[0] + 1440])} if t else set()
    gap = gaps.pop() if len(gaps) == 1 else None
    n = sum(map(len, days.values()))
    words = (None if not n else "every minute" if gap == 1 else f"every {gap} min" if gap and gap < 60 else "hourly" if gap == 60
             else ("daily" if len(t) == 1 else f"{len(t)}× daily") if every else f"{n}× weekly" if n > 1 else "weekly")
    if dated:
        months = set().union(*(x["Month"] or range(1, 13) for x in dated))
        on = "monthly" if len(months) == 12 else "yearly" if len(months) == 1 else f"{len(months)}× yearly"
        words = f"{words} and {on}" if words else on
    limited = weekly and all(x["Month"] for x in weekly) and set().union(*(x["Month"] for x in weekly))
    return words + " in " + ", ".join(MONTHS[m - 1] for m in sorted(limited)) if limited else words

# --- what is scheduled on this machine

def launchd_jobs():
    """Each plist's job; a plist launchd wouldn't run (unreadable, wrong types, a time out of range) is left out."""
    jobs = {}
    if not shutil.which("launchctl") or not C["launch_agents"].is_dir(): return jobs
    listed = {}  # label -> (pid or None, last exit), from one `launchctl list`: PID, Status, Label columns
    for l in subprocess.run(["launchctl", "list"], capture_output=True, text=True, errors="replace").stdout.split("\n"):
        m = re.match(r"(\S+)\t(-?\d+|-)\t(.+)$", l)
        if m: listed[m.group(3)] = (None if m.group(1) == "-" else m.group(1), None if m.group(2) == "-" else int(m.group(2)))
    up = {}  # pid -> seconds it has run, from `ps` etime ([[dd-]hh:]mm:ss)
    for l in subprocess.run(["ps", "-A", "-o", "pid=,etime="], capture_output=True, text=True, errors="replace").stdout.split("\n"):
        m = re.match(r"\s*(\d+)\s+(?:(\d+)-)?(?:(\d+):)?(\d+):(\d+)\s*$", l)
        if m: up[m.group(1)] = sum(int(v or 0) * k for v, k in zip(m.groups()[1:], (86400, 3600, 60, 1)))
    parent, mine, p = {}, set(), str(os.getpid())  # this build and the processes above it: a job running the build isn't a run to show
    for l in subprocess.run(["ps", "-A", "-o", "pid=,ppid="], capture_output=True, text=True, errors="replace").stdout.split("\n"):
        m = re.match(r"\s*(\d+)\s+(\d+)\s*$", l)
        if m: parent[m.group(1)] = m.group(2)
    while p in parent and p not in mine: mine.add(p); p = parent[p]
    for p in sorted(C["launch_agents"].glob("*.plist")):
        try:
            pl = plistlib.loads(p.read_bytes())
            cal = pl.get("StartCalendarInterval")
            cals = cal if isinstance(cal, list) else [cal] if cal else []
            spec = plist_spec(cals)
        except Exception: continue
        label = name(pl.get("Label")) or p.stem
        pid, code = listed.get(label, (None, None))
        running = pid is not None
        interval = pl.get("StartInterval") if type(pl.get("StartInterval")) is int and pl["StartInterval"] > 0 else None
        args = [str(a) for a in pl.get("ProgramArguments") or [pl.get("Program", "")]] if isinstance(pl.get("ProgramArguments") or [], list) else []
        logs = [Path(pl[k]).expanduser() for k in ("StandardOutPath", "StandardErrorPath") if isinstance(pl.get(k), str)]
        stamps = [f.stat().st_mtime for f in logs if os.path.isfile(f)]
        jobs[label] = {
            "schedule": every(interval) if interval else ", ".join(" ".join(str(c.get(k, "*")) for k in RANGES) for c in cals),
            "vendor": ".app/Contents/" in str(args),
            "loaded": label in listed,
            # a running job's last exit is history, unless launchd keeps it alive, it didn't end on a stop (SIGTERM, -15) and
            # it was restarted within the hour: then it is crashing now
            "exit": code if not running or (pl.get("KeepAlive") and code not in (None, 0, -15) and up.get(pid, 3600) < 3600) else None,
            "running": running, "up": up.get(pid) if running and pid not in mine else None,  # seconds this run has gone on
            "spec": spec or None,
            "interval": interval,
            "oneoff": bool(cals) and all("Month" in c and "Day" in c for c in cals),
            "daemon": bool(pl.get("KeepAlive") or (pl.get("RunAtLoad") and not cals and not interval)),
            "keepalive": bool(pl.get("KeepAlive")),
            "log_at": dt.datetime.fromtimestamp(max(stamps)).replace(microsecond=0) if stamps else None,
            "runner": runner(args) or p, "log": logs[0] if logs else None,
        }
    return jobs

MACROS = {"@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *", "@monthly": "0 0 1 * *", "@weekly": "0 0 * * 0",
          "@daily": "0 0 * * *", "@midnight": "0 0 * * *", "@hourly": "0 * * * *"}
INTERPRETERS = {"sh", "bash", "zsh", "python", "python3", "node", "ruby", "perl", "npx", "uvx", "bunx", "tsx", "ts-node"}  # the next word is the script
WRAPPERS = {"env", "exec", "nice", "nohup", "caffeinate", "timeout", "flock", "chronic", "ionice"}  # their own args come first
RUNNERS = INTERPRETERS | WRAPPERS
PACKAGERS = {"npm", "pnpm", "yarn", "bun", "uv", "poetry"}  # `npm run build` runs build
BUILTINS = {"cd", "source", ".", "test", "[", "[[", "echo", "printf", "export", "set", "true", "false", ":", "sleep", "ulimit", "umask"}

def cron_words(cmd):
    """A crontab command as shell words and operators, as cron's shell reads it; `sh -c "..."` is read inside."""
    lex = shlex.shlex(cmd, posix=True, punctuation_chars=True)
    lex.whitespace_split = True
    try: words = list(lex)
    except ValueError: words = re.sub(r"[\"']", "", cmd).split()  # an unclosed quote
    for i, w in enumerate(words[:-1]):
        if re.fullmatch(r"-\w*c\w*", w) and i and Path(words[i - 1]).name in {"sh", "bash", "zsh"}:
            return cron_words(words[i + 1]) + words[i + 2:]
    return words

def cron_name(cmd):
    """The script a crontab command runs: past shells, interpreters, wrappers, builtins like `cd dir &&`, flags,
    numbers, redirects and VAR=value. After an interpreter, the next word; after a wrapper, its last word with a /
    in it, else its last word."""
    seg = []
    for w in cron_words(cmd) + [";"]:
        if w not in {"&&", "||", ";", "|", "&", "(", ")"}:
            seg.append(w); continue
        words, skip = [], False
        for k, x in enumerate(seg):
            if skip or x.startswith("-") or "=" in x or x.isdigit() and k + 1 < len(seg) and re.fullmatch(r"[<>&]+", seg[k + 1]):
                skip = False; continue
            if re.fullmatch(r"[<>&|]+", x):
                skip = not x.endswith("&") and x != ">&"; continue  # a redirect: its file, or `2>&1`'s fd, isn't the script
            if not x.isdigit(): words.append(x)
        if words and words[0] not in BUILTINS and Path(words[0]).name not in BUILTINS:
            if Path(words[0]).name in PACKAGERS and "run" in words[1:]: words = words[words.index("run", 1) + 1:] or words
            names = [Path(x).name for x in words]
            i = max(k for k, n in enumerate(names) if n in RUNNERS) if names[0] in RUNNERS else -1
            rest = words[i + 1:] or [words[i]]
            if i < 0 or names[i] in INTERPRETERS: return Path(rest[0]).name
            return Path(next((x for x in reversed(rest) if "/" in x), rest[-1])).name
        seg = []
    return "?"

def cron_output(cmd, env={}):
    """The file a crontab command's output goes to (stdout's, else stderr's), relative to $HOME, where cron runs it.
    A relative path is from the line's last `cd`. Variables come from the crontab's own NAME=value lines; one it
    doesn't set, or a name worked out as it runs ($(date)), stays in the path with its $."""
    words, outs, cwd = cron_words(cmd), {}, "."
    for i, w in enumerate(words[:-1]):
        to, fd = words[i + 1], words[i - 1] if i and words[i - 1].isdigit() and words[i - 1] + w in cmd else "1"  # `2>`, not `3 >`
        if w == "cd" and (not i or words[i - 1] in {"&&", ";", "("}): cwd = to
        elif w in (">", ">>", ">|") or w in ("&>", "&>>") or w == ">&" and not to.isdigit() and to != "-":
            outs.setdefault(fd, to)
        elif Path(w).name == "tee" and i and words[i - 1] == "|":
            outs.setdefault("1", next((x for x in words[i + 1:] if not x.startswith("-")), None))
    f = next((outs[k] for k in "12" if outs.get(k, "/dev/null") != "/dev/null"), outs.get("1") or outs.get("2"))
    env = {"HOME": str(Path.home()), "LOGNAME": os.environ.get("USER", ""), "USER": os.environ.get("USER", "")} | env
    expand = lambda x: Path(re.sub(r"\$\{?(\w+)\}?", lambda m: env.get(m[1], m[0]), re.sub(r"`[^`]*`", "$", x))).expanduser()
    return f and Path.home() / expand(cwd) / expand(f)

def cron_jobs():
    """Crontab lines as jobs named cron:<script name>; a later line with the same name gets a numeric suffix.
    Cron keeps no exit codes; the file a line sends its output to says when it last ran."""
    jobs, env = {}, {}
    if not shutil.which("crontab"): return jobs
    tab = subprocess.run(["crontab", "-l"], capture_output=True, text=True, errors="replace").stdout
    for line in tab.split("\n"):
        parts, var = line.split(), re.match(r"\s*(\w+)\s*=\s*(.*)", line)
        if var: env[var[1]] = var[2].strip().strip("\"'")
        if not parts or line.lstrip().startswith("#") or var: continue
        macro = parts[0] in MACROS
        expr = MACROS[parts[0]] if macro else " ".join(parts[:5])
        cmd = re.split(r"\s+", line.strip(), maxsplit=1 if macro else 5)[-1] if len(parts) > (1 if macro else 5) else ""
        if not cmd or parts[0].startswith("@") and not macro: continue  # @reboot: no calendar to check
        log = cron_output(cmd, env)
        unset = log and re.search(r"\$\w*", str(log))
        has_log = bool(log and str(log) != "/dev/null" and not unset)
        loop = re.search(r"(?:^|\s)OPS_LOOP=([\w.-]+)", cmd)  # the kit's claude-run logs the loop under $OPS_LOOP
        name = "cron:" + (loop[1] if loop else log.stem if has_log and cron_name(cmd) in {"claude", "claude-run"} else cron_name(cmd))
        while name in jobs: name += "+"
        jobs[name] = {"spec": cron_spec(expr), "schedule": expr, "loaded": True, "vendor": False, "oneoff": False,
                      "exit": None, "interval": None, "daemon": False, "has_log": has_log,
                      "unset": unset and unset[0],
                      "log_at": dt.datetime.fromtimestamp(log.stat().st_mtime).replace(microsecond=0) if log and os.path.isfile(log) else None,
                      "runner": runner(cron_words(cmd)), "log": log if has_log else None}
    return jobs

# --- what defines a loop: links to its charter, Orders, prompt, run script and latest report. A link is the file's
# page on GitHub when it is on its repo's default branch, else its path for you to copy; never the file's contents.

def runner(args):
    """The script a job runs: the last argument naming a file in your home folder (`bash run.sh`, `node watch.mjs`)."""
    files = [Path(a).expanduser() for a in args if a.startswith(("/", "~"))]
    return next((f.resolve() for f in reversed(files) if os.path.isfile(f) and Path.home().resolve() in f.resolve().parents), None)

def git(cwd, *args):
    return subprocess.run(["git", "-C", str(cwd), *args], capture_output=True, text=True).stdout.strip()

@functools.cache
def origin(top):
    """(owner/name, default branch ref) of a checkout whose origin is on GitHub, else None."""
    m = re.search(r"github\.com[:/]([^/]+/[^/]+?)(?:\.git)?$", git(top, "remote", "get-url", "origin"))
    return (m.group(1), git(top, "symbolic-ref", "--short", "refs/remotes/origin/HEAD") or "origin/main") if m else None

@functools.cache
def fetched(top):
    """Fetch a checkout once a build, so a clone nobody pulls still reads today's default branch. It leaves FETCH_HEAD
    alone: the checkout's own loop may be pulling at the same moment, and two fetches writing it break that pull."""
    try: subprocess.run(["git", "-C", top, "fetch", "-q", "--no-write-fetch-head", "origin"], capture_output=True, timeout=60, env={**os.environ, "GIT_TERMINAL_PROMPT": "0"})
    except subprocess.TimeoutExpired: pass

def on_github(path, fresh=False):
    """(owner/name, ref, path in the repo) when path is on its GitHub checkout's default branch, else None. The default
    branch decides, not this checkout's files, so a stale or partial clone gives the same answer; `fresh` fetches it
    first, for a file whose contents are read."""
    top = git(next(a for a in (path, *path.parents) if a.is_dir()), "rev-parse", "--show-toplevel")
    o = top and origin(top)
    if not o: return None
    if fresh: fetched(top)
    rel = path.resolve().relative_to(Path(top).resolve()).as_posix()
    return (*o, rel) if subprocess.run(["git", "-C", top, "cat-file", "-e", f"{o[1]}:{rel}"], capture_output=True).returncode == 0 else None

def exists(path):
    return path.exists() or bool(on_github(path))

def read(path):
    g = on_github(path, fresh=True)
    return git(path.parent, "show", f"{g[1]}:{g[2]}") if g else path.read_text(errors="ignore")

def tilde(path):
    s, h = str(path), str(Path.home())
    return "~" + s[len(h):] if s == h or s.startswith(h + "/") else s

def where(path):
    if not path: return None
    g = on_github(path)
    return f"https://github.com/{g[0]}/blob/{g[1].split('/', 1)[1]}/{urllib.parse.quote(g[2])}" if g else tilde(path.resolve())

def locate(cell, project, roots):
    """The one file a registry cell's first backticked path names, looked for from your home (`~/…`), the registry's folder,
    and each checkout under memo_roots, dropping the cell's leading folders that end the checkout's path (`app/docs/X.md`
    in …/app); a bare name also in the docs/ of the repo named after the project. None unless they all are one file (two
    checkouts of a repo hold the same one)."""
    m = re.search(r"`([^`]+\.\w+)`", cell or "")
    if not m: return None
    t = Path(m.group(1)).expanduser()
    cands = {t} if t.is_absolute() else {C["registry"].parent / t}
    for repo, tops in ({} if t.is_absolute() else roots).items():
        for top in tops:
            cands |= {top.joinpath(*t.parts[k:]) for k in range(len(t.parts)) if k == 0 or top.parts[-k:] == t.parts[:k]}
            if norm(repo) == norm(project): cands.add(top / "docs" / t)
    found = {c.resolve() for c in cands if c.is_file()}
    # the same file in a repo's main checkout and a linked worktree (whose .git is a file): the main checkout's, every time
    linked = lambda f: next(((a / ".git").is_file() for a in f.parents if (a / ".git").exists()), False)
    return min(found, key=lambda f: (linked(f), str(f))) if len({where(f) for f in found}) == 1 else None

def report_folder(charter, text):
    """The folder the charter's report section names (a heading with "report" in it, then `docs/ops-reports/YYYY-MM-DD.md`),
    found from the nearest folder above the charter that has it."""
    for sec in re.split(r"^(?=#{1,4} )", text, flags=re.M):
        m = re.match(r"#{1,4} .*report", sec, re.I) and re.search(r"([\w./-]+)/YYYY-MM-DD\.md", sec)
        if m: return next((a / m.group(1) for a in charter.parents if exists(a / m.group(1))), None)
    return None

def dated(folder):
    """The dated files (YYYY-MM-DD….md) directly in a folder, read from its repo's default branch when it's there, else from disk."""
    g, pat = on_github(folder, fresh=True), re.compile(r"\d{4}-\d{2}-\d{2}.*\.md$")
    names = git(folder, "ls-tree", "--full-tree", "--name-only", f"{g[1]}:{g[2]}").splitlines() if g else [f.name for f in folder.iterdir() if f.is_file()]
    return sorted(n for n in names if pat.match(n))

def newest_report(charter, text):
    """The latest dated file in the charter's report folder."""
    folder = report_folder(charter, text)
    latest = folder and max((n for n in dated(folder) if re.match(r"\d{4}-\d{2}-\d{2}\.md$", n)), default=None)
    return latest and folder / latest

def job_links(j):
    """A local job's script (else its plist) and its log file."""
    j = j or {}
    return {"runner": where(j.get("runner")), "log": tilde(Path(j["log"]).resolve()) if j.get("log") else None}

def goal(reg, roots):
    """A registry loop's charter and its text, its Orders and lessons (the first `orders/<name>.md` or `lessons/<name>.md` its charter names that is beside it, or one folder up, and for Orders whose title names the loop when it names any),
    its Mission (the text inside `mission` markers, less a leading `## Mission` heading, the box's own title), the Floor that Mission keeps and the Target of its Orders, each with its whole line."""
    charter = locate(reg.get("Charter"), reg.get("Project", ""), roots)
    text = read(charter) if charter else ""
    # beside the charter, or one folder up for a charter in docs/loops/, as new-loop writes them
    beside = lambda d, ok=lambda f: True: next((f for n in re.findall(rf"{d}/([\w.-]+\.md)", text) for f in (charter.parent / d / n, charter.parent.parent / d / n) if exists(f) and ok(f)), None)
    # an Orders file whose `# Orders: <loop>, …` title names loops is theirs alone, so a charter that only cites another loop's Orders doesn't take them
    owners = lambda f: (m := re.match(r"#\s*Orders:\s*(.+)", read(f))) and set(re.split(r"[\s,]+", m.group(1).strip()))
    orders = beside("orders", lambda f: reg["Loop"] in (owners(f) or {reg["Loop"]}))
    kept = "".join(re.findall(r"<!-- mission -->(.*?)<!-- /mission -->", text, re.S))
    floor = re.search(r"^[-*\s]*\*\*Floor:\*\*\s*(.+?)\s*$", kept, re.M)
    md = read(orders) if orders else ""
    target = re.search(r"^[-*\s]*\**Target(?::\**|\**:)\s*(.+?)\s*$", md, re.M | re.I)
    return {"charter_file": charter, "text": text, "orders_file": orders, "lessons_file": beside("lessons"), "checkpoints": checkpoints(md), "mission": re.sub(r"\A#+[ \t]*Mission[ \t]*\n", "", kept.strip()).strip() or None,
            "floor": floor.group(1) if floor else None, "target": target.group(1) if target else None,
            "floor_line": floor.group(0).strip() if floor else None, "target_line": target.group(0).strip() if target else None}

def iso(s):
    try: return dt.date.fromisoformat(s)
    except (TypeError, ValueError): return None

NEXT = re.compile(r"^[-*\s]*\**Next check(?::\**|\**:)\**\s*(\S+)", re.M | re.I)
def checkpoints(md):
    """An Orders file's checkpoints, the dates its supervisor chose to look again: its `Next check:` date (None when it has
    none) and each date in an Order row's Read date cell, with the Order's name. A date stays a checkpoint until the
    supervisor's edit moves or removes it."""
    m = NEXT.search(md)
    rows = []
    for head, body in tables_in(md):
        due = next((i for i, h in enumerate(head) if "read" in h), None) if head[0] == "order" else None
        rows += [(d, plain(c[0], 80)) for c in body if due is not None and due < len(c) for d in map(iso, DAY.findall(c[due])) if d]
    return {"next": iso(m.group(1).rstrip(".,;")) if m else None, "orders": rows}

def memo_checkouts():
    gh = C["waiting"].get("github") or {}
    return checkouts(gh.get("owner"), tuple(gh.get("memo_roots", ())))

def definitions(reg, kind, ref, item, roots):
    """A registry loop's charter, its Orders and lessons (the first `orders/<name>.md` or `lessons/<name>.md` its charter names that is beside it, or one folder up), its prompt (a
    routine's claude.ai page, a desktop task's SKILL.md), its latest report, whether the charter says `status: paused`, the
    Mission it keeps inside `mission` markers and that Mission's Floor, and the Target line of its Orders."""
    g = goal(reg, roots)
    charter, text, orders = g["charter_file"], g["text"], g["orders_file"]
    task = C["tasks"] / ref / "SKILL.md"
    return {"charter": where(charter), "orders": where(orders), "mission": g["mission"], "floor": g["floor"], "target": g["target"],
            "next_check": g["checkpoints"]["next"] and g["checkpoints"]["next"].isoformat(),
            "prompt": f"https://claude.ai/code/routines/{item['id']}" if kind == "routine" and (item or {}).get("id")
                      else where(task) if kind == "task" and task.is_file() else None,
            "report": where(report := newest_report(charter, text) if charter else None),
            "charter_file": charter, "orders_file": orders, "lessons_file": g["lessons_file"], "report_file": report,
            "reports_dir": charter and report_folder(charter, text),
            "charter_paused": bool(re.search(r"^status:[ \t]*paused\b", text, re.M))}

# --- the ledger claude-run and ops-check append to

def fixture_jobs(f):
    """Jobs from a fixture file in place of launchd and the crontab, for a replay: {label: {"cron": "30 9 * * *"} or
    {"interval": seconds}, optionally "loaded" (default true), "exit" and "up" (running now, for that many seconds)}. Nothing on this machine is read."""
    jobs = {}
    for label, j in json.loads(f.read_text()).items():
        spec = cron_spec(j["cron"]) if j.get("cron") else None
        jobs[label] = {"schedule": j.get("cron") or (every(j["interval"]) if j.get("interval") else ""),
                       "vendor": False, "loaded": j.get("loaded", True), "exit": j.get("exit"), "spec": spec,
                       "interval": j.get("interval"), "oneoff": False, "daemon": False, "keepalive": False,
                       "log_at": None, "runner": None, "log": None, "running": "up" in j, "up": j.get("up")}
    return jobs

def ledger(now):
    """Runs by loop. A line counts with a loop name and a date it can read; its date becomes local time, so runs sort by
    when they happened, not by where they sit in the file."""
    runs = []
    for l in lines(C["ledger"]):
        try: r = json.loads(l)
        except (ValueError, RecursionError): continue
        loop, date = (name(r.get("loop")), when(r.get("date"))) if isinstance(r, dict) else (None, None)
        if loop and date and date <= now:  # a replay at a past time sees only what had happened by then
            runs.append({**r, "loop": loop, "date": date.isoformat(), "cost": money(r.get("cost")),
                         "detail": "" if r.get("detail") is None else str(r["detail"])})
    if not runs: return {}, None, {}
    runs.sort(key=lambda r: r["date"])
    by = {}
    for r in runs: by.setdefault(r["loop"], []).append(r)
    since, day = (now - dt.timedelta(days=WINDOW)).isoformat(), (now - dt.timedelta(days=1)).isoformat()
    first = min(r["date"] for r in runs)[:10]
    out = {}
    for loop, rs in by.items():
        checks = [r for r in rs if "check" in r]
        claude = [r for r in rs if "check" not in r]
        win_checks = [r for r in checks if r["date"] >= since]
        win_claude = [r for r in claude if r["date"] >= since]
        if checks:
            last_ok, detail = checks[-1]["check"] == "pass", checks[-1]["detail"]
            passes, total = sum(r["check"] == "pass" for r in win_checks), len(win_checks)
        else:
            last_ok = not failed(claude[-1])
            detail = f"run ended {claude[-1].get('subtype')} (exit {claude[-1].get('exit')})"
            passes, total = sum(not failed(r) for r in win_claude), len(win_claude)
        at = [dt.datetime.fromisoformat(r["date"]) for r in (checks or claude)[-11:]]  # one kind: a run logs its own line and its check's
        gaps = [b - a for a, b in zip(at, at[1:])]; gap = statistics.median(gaps or [dt.timedelta()])
        last7 = [r["check"] for r in checks[-7:]]
        history = "".join("p" if r["check"] == "pass" else "f" for r in checks[-10:]) if checks else \
                  "".join("f" if failed(r) else "p" for r in claude[-10:])
        # the last day's runs for the Timeline, `start|p or f|secs`, the start with its offset. claude-run logs a run as it
        # ends, so it started its secs before; its result is the last check before the next run, else its own exit. With
        # no run lines, each check is the run.
        at = [k["date"] for k in checks]
        def mark(r, until):
            k = bisect.bisect_left(at, until) - 1
            ok = checks[k]["check"] == "pass" if k >= 0 and at[k] >= r["date"] and "check" not in r else \
                 r["check"] == "pass" if "check" in r else not failed(r)
            secs = round(finite(r.get("secs")) or 0)
            start = (dt.datetime.fromisoformat(r["date"]) - dt.timedelta(seconds=secs)).astimezone().isoformat(timespec="minutes")
            return f"{start}|{'p' if ok else 'f'}|{secs}"
        own = claude or checks
        runs_day = " ".join(mark(r, until) for r, until in zip(own, [r["date"] for r in own[1:]] + ["~"]) if r["date"] >= day)
        out[loop] = {
            "last": max(r["date"] for r in rs), "last_ok": last_ok, "detail": clip(detail),
            "secs": finite(claude[-1].get("secs")) if claude else None,
            "usual": statistics.median(s) if (s := [v for r in claude[-10:] if (v := finite(r.get("secs")))]) else None,
            "passes": passes, "total": total, "chronic": last7.count("fail") >= 3,
            "fails7": f"{last7.count('fail')} of last {len(last7)}",
            "cost": round(sum(r["cost"] for r in win_claude), 2),
            "spike": spike(claude),
            "has_checks": bool(checks), "history": history, "runs_day": runs_day or None,
            "gap": gap, "steady": len(gaps) >= 3 and max(gaps) <= 1.5 * gap,  # an outage in the window isn't a rhythm
        }
    return out, first, by

def spike(claude):
    """(the last run's cost, its usual) when the last run is one the heartbeat's cost alert names: over 3x the median of the
    up to 14 runs before it that cost anything, at least 5 of them, and more than any of those. Both leave out the advisor's
    share, unless every run used its model, by the kit's own rule and setting (bin/heartbeat.py, own_costs)."""
    if "AGENT_OPS_ADVISOR" in os.environ: advisor = os.environ["AGENT_OPS_ADVISOR"]
    else:
        try: advisor = json.loads((Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude") / "settings.json").read_text()).get("advisorModel")
        except (OSError, ValueError, AttributeError): advisor = None
        if not isinstance(advisor, str): advisor = None
    runs = [r for r in claude if r["cost"]][-15:]
    if len(runs) < 6 or not claude[-1]["cost"]: return None
    shares = [{m: v for m, v in ms.items() if advisor and advisor in m} if isinstance(ms := r.get("models"), dict) else None for r in runs]
    if all(s for s in shares if s is not None): shares = [None] * len(runs)  # in every run, so the loop's own model
    *prior, last = [r["cost"] - sum(v for v in (s or {}).values() if type(v) in (int, float) and 0 <= v <= r["cost"]) for r, s in zip(runs, shares)]
    usual = sorted(prior)[len(prior) // 2]
    return (round(last, 2), usual) if last > max(3 * usual, *prior) else None

def spend(by, now, place):
    """Every Claude run of the last WINDOW days, summed into rows by loop, day, model and week, so the page can add them up
    any way and get COSTS.md's numbers: the heartbeat's rules, Claude runs only (no check lines), the heartbeat's own loop
    left out, and weeks as rolling 7 days back from now. A failed run's cost is also counted as wasted. claude-run logs each
    model's share of a run (`models`); a run without one, as every run logged before it, is model unknown. A run counts once,
    on the model that cost most in it. place: a loop's (project, scope)."""
    week, fortnight, since = (now - dt.timedelta(days=d) for d in (7, 14, WINDOW))
    sums = {}
    for loop, rs in by.items():
        if loop == "heartbeat": continue
        project, scope = place(loop)
        for r in rs:
            at = dt.datetime.fromisoformat(r["date"])
            if "check" in r or at < since: continue
            period = "this week" if at >= week else "last week" if at >= fortnight else "earlier"
            ms = r.get("models") if isinstance(r.get("models"), dict) else {}
            shares = {str(m): v for m, c in ms.items() for v in [finite(c)] if v and v > 0}
            total = sum(shares.values())
            shares = {m: v * r["cost"] / total for m, v in shares.items()} if total else {"unknown": r["cost"]}
            top, bad = max(shares, key=shares.get), failed(r)
            for m, c in shares.items():
                row = sums.setdefault((loop, at.date(), period, m), {"loop": loop, "project": project, "scope": scope, "day": at.date().isoformat(),
                                                                     "period": period, "model": m, "runs": 0, "failed": 0, "cost": 0, "wasted": 0})
                row["cost"] += c; row["wasted"] += c * bad
                if m == top: row["runs"] += 1; row["failed"] += bad
    return [{**r, "cost": round(r["cost"], 4), "wasted": round(r["wasted"], 4)} for r in sums.values()]

# an improvements.jsonl change, as fleet/README.md "Improver history" defines it: the line the improver opens it with, the
# line improve_read.py reads it with, and the improver's revert line
OPENS = ("id", "date", "loop", "pr", "change", "trace", "hypothesis", "metric", "better", "targets", "runs", "read_date")
READS = ("outcome", "moved", "baseline", "after", "pass_rate_before", "pass_rate_after", "result")
IMPROVEMENT = OPENS + ("friction",) + READS + ("revert_pr",)  # friction: the 1% line it acts on, when it does

def improvements(scope_of):
    """The improver's history from improvements.jsonl: a line per change when its PR opens, then lines with the same id
    as it is read (append only; later fields win, and a null never erases one). Rows of scalars, newest first, scoped like their loop: a list (the
    trace's links) as one link a line, anything else not a number or true/false as text."""
    by = {}
    for l in lines(C["improvements"]):
        try: r = json.loads(l)
        except (ValueError, RecursionError): continue
        if isinstance(r, dict) and name(r.get("id")):
            by[str(r["id"])] = {**by.get(str(r["id"]), {}), **{k: v for k, v in r.items() if v is not None}}
    cell = lambda v: (v if v is None or isinstance(v, (int, float, bool)) else "\n".join(map(str, v)) if isinstance(v, list)
                      else json.dumps(v) if isinstance(v, dict) else str(v))
    rows = [{**{k: cell(r.get(k)) for k in IMPROVEMENT}, "outcome": str(r.get("outcome") or "pending").lower(),
             "scope": scope_of.get(str(r["loop"]), "General")} for r in by.values() if name(r.get("loop"))]
    return sorted(rows, key=lambda r: str(r["date"] or ""), reverse=True)

QUESTION = {"id", "kind", "required", "ask", "help", "choices", "default", "repeat", "mission", "guide"}
KINDS = {"text", "longtext", "path", "choice", "cron", "number", "integer"}
CHOICE = {"value", "label", "help", "route"}

def questions():
    """The kit's new-loop questions (skills/new-loop/questions.json), so the page's prompt builder asks exactly what the
    skill asks. Rows of scalars in spec order: a question, then a row per choice (same id, its value set). The prompt
    lines go in meta. A spec with a key, kind or choice this build doesn't know gives no rows and a reason, so the form
    never asks a different question than the skill."""
    f = C["kit"] / "skills/new-loop/questions.json"
    if not f.is_file(): return [], [], None
    try: spec = json.loads(f.read_text())
    except ValueError as e: return [], [], f"{f}: {e}"
    rows, bad = [], []
    for form in ("new", "edit"):
        for n, q in enumerate(spec.get(form, [])):
            bad += [f"{form}.{q.get('id')}: unknown key {k}" for k in set(q) - QUESTION]
            if q.get("kind") not in KINDS: bad.append(f"{form}.{q.get('id')}: unknown kind {q.get('kind')}")
            row = {"form": form, "n": n, "id": q.get("id"), "kind": q.get("kind"), "required": bool(q.get("required")),
                   "repeat": bool(q.get("repeat")), "mission": bool(q.get("mission")), "ask": q.get("ask"), "help": q.get("help"),
                   "default": q.get("default"), "guide": where(C["kit"] / q["guide"]) if q.get("guide") else None,
                   "value": None, "label": None, "route": None}
            rows.append(row)
            for c in q.get("choices", []):
                bad += [f"{form}.{q.get('id')}.{c.get('value')}: unknown key {k}" for k in set(c) - CHOICE]
                rows.append({**row, "help": c.get("help"), "value": c.get("value"), "label": c.get("label"), "route": c.get("route")})
    prompts = [{"label": f"prompt {k}", "value": spec.get("prompt", {}).get(k)} for k in ("new", "edit")]
    if bad or not all(p["value"] for p in prompts): return [], [], f"{f}: " + "; ".join(bad or ["no prompt lines"])
    return rows, prompts, None
KPI = {"kpi": "kpi", "value": "kpi_value", "bar": "kpi_bar", "of": "kpi_of", "attempts": "kpi_attempts", "since": "kpi_since",
       "escalated": "kpi_escalated", "date": "kpi_date", "as_of": "kpi_as_of", "better": "kpi_better",
       "target_value": "target_value", "target_state": "target_state"}
OF = 2  # attempts the improver gets on a loop below its Floor before it goes to you
num = lambda v: isinstance(v, (int, float)) and not isinstance(v, bool)
ahead = lambda a, b, better: a < b if better == "lower" else a > b  # strictly better

def jsonl(f):
    out = []
    for l in lines(f):
        try: r = json.loads(l)
        except (ValueError, RecursionError): continue
        if isinstance(r, dict): out.append(r)
    return out

def frictions(n=7):
    """Each loop's last n `1%:` lines up to now, newest first, as {date, text}: what claude-run logs as `friction` when a run
    ends by naming the one thing that slowed it down. An idea for the improver, never evidence: checks judge changes."""
    by, now = {}, clock()
    for r in jsonl(C["ledger"]):
        at, text = when(r.get("date")), name(r.get("friction"))
        if text and name(r.get("loop")) and at and at <= now: by.setdefault(str(r["loop"]), []).append({"date": at.isoformat(), "text": clip(text, 300)})
    return {loop: sorted(fs, key=lambda f: f["date"], reverse=True)[:n] for loop, fs in by.items()}

def checks():
    """Each loop's check lines up to now, oldest first, with `at` parsed: the ledger's and those of the checks the builder runs."""
    by, now = {}, clock()
    for r in jsonl(C["ledger"]) + jsonl(C["goods"]):
        at = when(r.get("date"))
        if "check" in r and name(r.get("loop")) and at and at <= now: by.setdefault(str(r["loop"]), []).append({**r, "at": at})
    for rs in by.values(): rs.sort(key=lambda r: r["at"])
    return by

def qualities():
    """Each loop's Quality lines up to now, oldest first, with `at` parsed: what agent-ops-kit's bin/score logs after a run,
    the share of the run's artifacts its rubric's counted criteria all pass, against the rubric's bar, with the criteria that
    failed (`failed` counts; `advisory` is a judge not yet calibrated, logged and never counted)."""
    by, now = {}, clock()
    for r in jsonl(C["quality"]):
        at = when(r.get("date"))
        if name(r.get("loop")) and num(r.get("quality")) and at and at <= now: by.setdefault(str(r["loop"]), []).append({**r, "at": at})
    for rs in by.values(): rs.sort(key=lambda r: r["at"])
    return by

GOOD = re.compile(r"good: (-?[0-9]+(?:\.[0-9]+)?)(%?) (higher|lower|total)(?: (-?[0-9]+(?:\.[0-9]+)?))?")
def good(loop, ok, out, now, ran=None):
    """A check the builder runs counts its Good as ops-check does: the last `good: <value>[%] <higher|lower|total> [<bar>]`
    line of its output (`%` marks a share, `unit` on its line), a total turned into its gain since the latest total from 7 days
    or more before. One line a loop a day goes to the goods file, as the build runs more often than the loop. And, as ops-check
    carries a run's impact, the impact a passing check says goes there once for the run it checked (ran, when it ended), dated then."""
    rs = checks().get(loop, [])
    said = ok and ran and check_impact(out)
    if said and not any(r["at"] == ran and r.get("impact_tier") for r in rs):
        with open(C["goods"], "a") as f: f.write(json.dumps({"loop": loop, "date": ran.isoformat(), "check": "pass", **said}) + "\n")
    found = [m for m in (GOOD.fullmatch(l.rstrip()) for l in out.replace("\r", "").split("\n")) if m]
    if not found or any(r["at"].date() == now.date() for r in rs): return
    value, unit, better, bar = found[-1].group(1, 2, 3, 4)
    value, bar = (x and (float(x) if "." in x else int(x)) for x in (value, bar))
    line = {"loop": loop, "date": now.isoformat(), "check": "pass" if ok else "fail", **({"unit": unit} if unit else {})}
    if better == "total":
        before = [r["total"] for r in rs if num(r.get("total")) and r["at"].date() <= (now - dt.timedelta(days=7)).date()]
        line["total"], better, value = value, "higher", value - before[-1] if before else None
    if value is not None: line.update(value=value, better=better, **({"bar": bar} if bar is not None else {}))
    with open(C["goods"], "a") as f: f.write(json.dumps(line) + "\n")

LEVEL = re.compile(r"(at least|at most)\s+[$€£]?([\d,]*\.?\d+)", re.I)
def level(text):
    """(number, better) from the first `at least|at most <number>` in a Floor or Target, commas and a leading $, € or £ allowed, else None, as for
    a Floor that says it's `unmeasured: ` yet."""
    m = isinstance(text, str) and not text.startswith("unmeasured:") and LEVEL.search(text)
    if not m: return None
    n = m.group(2).replace(",", "")
    return float(n) if "." in n else int(n), "higher" if m.group(1).lower() == "at least" else "lower"

def kpi(loop, rs, opened, today, improver=True, floor=None, target=None):
    """A loop's KPI from its latest valued check, as of its date: met or below against its bar, measured with no bar, no KPI
    with no value. The bar is the Floor's level when it parses, else the check's own. Below carries since; with Improver on
    also the changes opened on it since, of the OF it gets. A value is also met or below its Target's level, or none."""
    bar = level(floor)
    valued = [{**r, "bar": bar[0], "better": bar[1]} if bar else r for r in rs if num(r.get("value"))]
    if not valued: return {"date": today, "loop": loop, "kpi": "no KPI", "target_state": "none"}
    last, aim = valued[-1], level(target)
    line = {"date": today, "loop": loop, "as_of": last["at"].date().isoformat(), "value": last["value"], "better": last.get("better"),
            **({"target_value": aim[0], "target_state": "below" if ahead(aim[0], last["value"], aim[1]) else "met"} if aim
               else {"target_state": "none"})}
    if not num(last.get("bar")): return {**line, "kpi": "measured"}
    line["bar"] = last["bar"]
    if not ahead(last["bar"], last["value"], last.get("better")): return {**line, "kpi": "met"}
    streak = []
    for r in reversed(valued):
        if not num(r.get("bar")) or not ahead(r["bar"], r["value"], r.get("better")): break
        streak.append(r)
    line.update(kpi="below", since=streak[-1]["at"].date().isoformat())
    if not improver: return line
    attempts = sum(c.get("loop") == loop and str(c.get("date") or "") >= line["since"] for c in opened)
    return {**line, "attempts": attempts, "of": OF, "escalated": attempts >= OF}

TIER = {"users": 3, "money": 3, "shipped": 2, "internal": 1, "none": 0}  # what a run changed: people or money, then a change live
REAL = 2  # shipped and up changed something outside the fleet; internal only made work for it
SAID = re.compile(r"[ \t*>#`-]*impact:[ \t*`]*(users|money|shipped|internal|none)(?=$|[ \t*:,\u2014\u2013`]|-(?:[ \t]|$))[ \t*:,\u2014\u2013`-]*(.*?)[ \t*`]*", re.I)

def check_impact(out):
    """The impact a check prints itself, as agent-ops-kit's bin/impact.jq reads it: the last `Impact: <tier> - <words>` line
    outside code fences, a list dash, heading, bold or backticks around it fine, the tier standing alone (users-facing is no
    tier), a bare none being nothing changed. {} when there is none."""
    fenced, last = False, None
    for l in (out or "").split("\n"):
        if re.match(r"\s*```", l): fenced = not fenced
        elif not fenced and (m := SAID.fullmatch(l.rstrip("\r"))): last = m
    if not last: return {}
    tier, words = last[1].lower(), last[2] or ("nothing changed outside the fleet" if last[1].lower() == "none" else "")
    return {"impact_tier": tier, "impact": words[:200]} if words else {}

def impact(rs, now):
    """A loop's impact, in its runs' own words: agent-ops-kit's claude-run asks each run what it changed outside the fleet
    (`impact_tier`, `impact`) and ops-check carries that onto the check line, or a check says it itself. Only a passing check
    vouches. Returns (best, since, missed): the best of the last 7 days that changed something outside the fleet, highest tier
    then newest; the newest such ever, so how long it has gone without; and what a run said it missed (tier none) after that.
    A run that said nothing is unknown, never none. rs: its check lines, oldest first."""
    said = [r for r in rs if r.get("impact_tier") in TIER and str(r.get("impact") or "").strip()]
    real = [r for r in said if r.get("check") == "pass" and TIER[r["impact_tier"]] >= REAL]
    week = now - dt.timedelta(days=7)
    best = max((r for r in real if r["at"] >= week), key=lambda r: (TIER[r["impact_tier"]], r["at"]), default=None)
    since = real[-1] if real else None
    missed = next((r for r in reversed(said) if r["impact_tier"] == "none" and (not since or r["at"] > since["at"])), None)
    return said and (best, since, missed)

def evals():
    """The replay eval's latest scores (eval/result.json, written by eval/replay.py --json) as `Eval:` meta lines, so
    the dashboard shows them beside the KPIs; with no result yet, one line says it isn't measured."""
    try: r = json.loads(C["eval"].read_text())
    except (OSError, ValueError): return [{"label": "Eval: Replay", "value": "not measured"}]
    pct = lambda v: f"{round(100 * v)}%" if isinstance(v, (int, float)) else "not measured"
    floor = (r.get("floor") or {}).get("detection")
    out = [{"label": "Eval: Replay window", "value": str(r.get("window"))}]
    for k, who in (("fleet", "Replay, dashboard"), ("heartbeat", "Replay, heartbeat")):
        s = r.get(k)
        if not isinstance(s, dict): continue
        out.append({"label": f"Eval: {who}", "value": f"catches {pct(s.get('detection'))} of real incidents ({s.get('detected')} of {s.get('incidents')})"
                    + (f", floor {pct(floor)}" if k == "fleet" and floor is not None else "") + f" · {pct(s.get('false_share'))} of its flags are false alarms"
                    + (f" · flags in {s['median_hours']} h (median)" if s.get("median_hours") is not None else "")})
    if isinstance(r.get("attention"), dict): out.append({"label": "Eval: Messages to you", "value": f"{r['attention'].get('per_day')} a day"})
    return out + reverts()

def reverts():
    """The latest week of fleet/revert_read.py --record as an `Eval:` meta line: the graded merges reverted or fixed within
    7 days, and the repo with the highest rate; nothing until the first week is recorded."""
    weeks = [w for w in jsonl(C["reverts"]) if isinstance(w.get("total"), dict) and isinstance(w.get("repos"), dict)]
    if not weeks: return []
    w, t = weeks[-1], weeks[-1]["total"]
    if not t.get("merged"): return [{"label": "Eval: Graded merges reverted or fixed in 7 days", "value": f"no graded merges, week of {w['week']}"}]
    worst = max(w["repos"].items(), key=lambda kv: (kv[1].get("rate") or 0, kv[1].get("merged") or 0))
    return [{"label": "Eval: Graded merges reverted or fixed in 7 days",
             "value": f"{round(100 * t['rate'])}% ({t['reverted']} reverted, {t['fixed']} fixed, of {t['merged']}), week of {w['week']}"
                      + (f" · highest {worst[0]} {worst[1]['reverted'] + worst[1]['fixed']} of {worst[1]['merged']}" if worst[1].get("rate") else "")}]

def discovered(jobs, routines, tasks, led, week):
    """With no registry, everything found stands in for its own row: loops for scheduled jobs, routines, tasks and
    recent ledger names, services for jobs launchd keeps running. One-offs and vendors' jobs keep their own paths."""
    mine = {k: j for k, j in jobs.items() if j["loaded"] and not j["vendor"] and not j["oneoff"]}
    named = {norm(n): n for n in led}  # a job named after a ledger loop is that loop: com.me.digest, cron:digest.sh
    stem = lambda k: Path(k[5:]).stem if k.startswith("cron:") else k.rsplit(".", 1)[-1]
    loops = []
    for k, j in mine.items():
        n = named.get(norm(stem(k)))
        if not j["daemon"]: loops.append({"Loop": n if n and n not in {r["Loop"] for r in loops} else k, "Job": k,
                                          "Runtime": "cron" if k.startswith("cron:") else "mac", "Schedule": j["schedule"]})
    loops += [{"Loop": n, "Job": f"routine:{n}", "Runtime": "cloud", "Schedule": r.get("cron") or "on event"}
              for n, r in routines.items() if r.get("enabled") and (r.get("cron") or r.get("last_finished_at"))]
    loops += [{"Loop": t, "Job": f"task:{t}", "Runtime": "app", "Schedule": x.get("cron") or ""} for t, x in tasks.items() if x.get("enabled")]
    loops += [{"Loop": n, "Job": ""} for n, l in led.items() if l["last"] >= week and n not in {r["Loop"] for r in loops}]
    services = [{"Service": k, "Job": k, "What it is": "kept running by launchd" if j["keepalive"] else "runs once at login"}
                for k, j in mine.items() if j["daemon"]]
    return loops, services

def tables(md=None):
    """The registry's Registry, Services and Break-glass rows (from `md`, else the registry file), and what's wrong with the
    rows left out. A loop's name is letters, digits, _ . and -, and not you, nobody or adhoc, so it is a file name, a
    ledger key and a graph node as written."""
    md = "\n".join(lines(C["registry"])) if md is None else md
    (registry, b1), (services, b2), (glass, b3) = (table(md, "Registry", "Loop"), table(md, "Services", "Service"),
                                                   table(md, "Break-glass"))
    ok = lambda n: re.fullmatch(r"[A-Za-z0-9_.-]+", n) and n.lower() not in ("you", "nobody", "adhoc")
    b1 += [f"Registry row {r['Loop'][:60]}: a loop name is letters, digits, _ . and -, and not you, nobody or adhoc" for r in registry if not ok(r["Loop"])]
    b1 += [f"Registry row {r['Loop'][:60]}: Improver is on or blank" for r in registry if r.get("Improver", "").lower() not in ("", "on")]
    return [r for r in registry if ok(r["Loop"])], services, glass, b1 + b2 + b3

opted_in = lambda reg: reg.get("Improver", "").lower() == "on"  # the improver may visit this loop

KITS = ("chief", "manager", "support", "scout", "medic", "writer", "builder", "analyst")  # the avatars dashboard/index.html draws
AVATAR = re.compile(rf"(?:({'|'.join(KITS)})(?: ([1-9][0-9]{{0,2}}))?)?")  # a kit and a look, 1 to 999, both optional
NAME = re.compile(r"(?:[A-Za-z0-9][A-Za-z0-9 ._'-]{0,31})?")  # a loop's name for people: one short line, no | or markup
initials = lambda words: "".join(re.findall(r"(?<![\w'-])[A-Z]", words, re.A)).lower()  # help from "Handles Every Letter Problem"
STANDS = re.compile(r"(?:[A-Za-z][A-Za-z ,.'&-]{0,79})?")  # a handle's Stands for as the page may write it: one plain line
short_name = lambda loop: re.sub(r"^(?:[\w-]+\.)+(?=[^.]+$)", "", loop)  # its Loop less any reverse-domain prefix, as the page shows it

FAN_IN = 5  # more loops than this naming you in Read by is a fan-in warning, which --check prints but doesn't fail on

def links(registry, services, glass, bad=(), health=False):
    """Each registry loop's Read by, Supervisor and Escalates to, and each break-glass entry's reason. A name is a loop's
    or service's name or its job, with or without the routine:/task: prefix, or you; any other name is kept as written, a
    reader the registry doesn't have. Supervisor, optional, is the one loop that writes this loop's Orders (or you): a
    parent that is no loop, or a chain that comes back to the row, is its supervisor_issue. Escalates to, optional, is
    where the loop sends what needs a person; blank means its project's manager, else the chief of staff, else you (always you for the chief). Once a loop
    has Role chief (master is read as chief), only it and the Break-glass table may reach you; escalation_issue says what breaks that. A cycle is
    drawn once, from its first loop by name; the other loops on it, and those whose chain runs into it, name that loop.
    Read by is checked too (not in health mode, whose rows have none): no reader but itself, a reader that is no loop,
    service or you, readers that only lead round loops (a cycle, or one nobody reads), and you on a loop with a supervisor loop.
    Returns (loops, break-glass reasons by name, issues that belong to no one loop: the `bad` rows tables() left out
    and Break-glass rows that name nothing, and warnings: more than FAN_IN loops read straight by you)."""
    # Parent: the one loop (or you, for the chief) that reads this loop, writes its Orders and takes its escalations. A
    # registry with the column reads it for all three; one without keeps the three columns it replaced
    registry = [{**r, **dict.fromkeys(("Read by", "Supervisor", "Escalates to"), r["Parent"].strip())} if "Parent" in r else r for r in registry]
    named = [(r["Loop"], r["Job"]) for r in registry] + [(r["Service"], r["Job"]) for r in services]
    alias = {k: n for n, j in named for k in (j, j.partition(":")[2]) if k} | {n: n for n, _ in named}
    cell = lambda r, k: r.get(k, "").strip()
    # Handle: the loop's one-word name in messages and other tools, an alias for its Loop. Stands for: the words its letters
    # are the initials of; once the registry has that column, every loop needs both. Name: what people call it, its Loop
    # less any prefix when blank. Avatar: a kit the dashboard draws and a look, the number that varies its colours
    taken, faces, said = {k.lower() for k in alias} | {"you", "nobody", "adhoc"}, {}, []
    acronyms = any("Stands for" in r for r in registry)
    shown = {}  # each name people see, casefolded, and the first loop that shows it
    for r in registry: shown.setdefault(short_name(r["Loop"]).casefold(), r["Loop"])
    for r in registry:
        h, kit, own = cell(r, "Handle").lower(), AVATAR.fullmatch(cell(r, "Avatar").lower()), {r["Loop"].lower(), r["Job"].lower(), r["Job"].partition(":")[2].lower()}
        means = cell(r, "Stands for")
        why = h and (not re.fullmatch(r"[a-z][a-z0-9-]{1,23}", h) and "a handle is one lowercase word of letters, digits and -"
                     or h in taken - own and "its handle is already a loop's, service's, job's or another handle's name")
        spelt = acronyms and (not h and "it has no handle: an acronym of what it does, with what it stands for"
                              or not re.fullmatch(r"[a-z]{3,6}", h) and "its handle is an acronym of 3 to 6 letters"
                              or initials(means) != h and f"its Stands for, {means or 'blank'}, doesn't spell {h.upper()} with its capitalised words")
        name = cell(r, "Name")
        bad_name = name and (not NAME.fullmatch(name) and "a name is up to 32 letters, digits, spaces and . _ ' -"
                             or shown.get(name.casefold(), r["Loop"]) != r["Loop"] and "its name is already another loop's")
        said += [f"{r['Loop']}: {i}" for i in (why, spelt, bad_name) if i] \
            + [f"{r['Loop']}: avatar {cell(r, 'Avatar')} is none of {', '.join(KITS)}, with a look from 1 to 999 or none"] * (not kit)
        if h and not why: taken.add(h); alias[h] = r["Loop"]
        if name and not bad_name: shown[name.casefold()] = r["Loop"]
        faces[r["Loop"]] = {"handle": h if h and not why else None, "stands": means if acronyms else None, "name": name if name and not bad_name else None,
                            "avatar": kit and kit[1] or None, "look": int(kit[2]) if kit and kit[2] else None}
    resolve = lambda c: "you" if c.lower() == "you" else alias.get(c, alias.get(c.lower(), c))
    reasons = {resolve(cell(g, "Who")): cell(g, "Why") for g in glass if cell(g, "Who")}
    roles = {r["Loop"]: {"master": "chief"}.get(v := cell(r, "Role").lower(), v) or None for r in registry}  # master: its old name
    projects = {r["Loop"]: r.get("Project", "") for r in registry}
    chiefs = [l for l, k in roles.items() if k == "chief"]
    managers = {}
    for loop, k in roles.items():
        if k == "manager": managers.setdefault(projects[loop], []).append(loop)
    def default(loop):
        up = [m for m in managers.get(projects[loop], [])[:1] + chiefs[:1] if m != loop and roles[loop] != "chief"]
        return up[0] if up else "you"
    # Checked by: the column's old name
    readers = {r["Loop"]: list(dict.fromkeys(resolve(c.strip()) for c in (cell(r, "Read by") or cell(r, "Checked by")).split(",") if c.strip())) for r in registry}
    out = {r["Loop"]: {"read_by": ", ".join(readers[r["Loop"]]),
                       "supervisor": resolve(cell(r, "Supervisor")) if cell(r, "Supervisor") else None,
                       "role": roles[r["Loop"]], "break_glass": reasons.get(r["Loop"]),
                       "escalates_to": resolve(cell(r, "Escalates to")) if cell(r, "Escalates to") else default(r["Loop"]),
                       "escalates_default": not cell(r, "Escalates to"), "moves": cell(r, "Moves") or None, "branch": cell(r, "Branch") or None,
                       "parent": resolve(cell(r, "Parent")) if cell(r, "Parent") else None,
                       "delivers_to": resolve(cell(r, "Delivers to")) if cell(r, "Delivers to") else None, **faces[r["Loop"]]} for r in registry}
    def cycles(key, what):
        """loop -> what is wrong with its `key` chain, or None. Each loop is walked once."""
        fate, said = {}, {}  # loop -> (the cycle's first loop, the cycle drawn from it) or None; loop -> its issue
        for start in out:
            at, up = {}, start
            while up in out and up not in fate and up not in at: at[up] = len(at); up = out[up][key]
            path = list(at)
            if up in at:
                ring = path[at[up]:]; i = ring.index(min(ring)); ring = ring[i:] + ring[:i]
                fate.update(dict.fromkeys(ring, (ring[0], " → ".join(ring + ring[:1]))))
                said.update({n: f"{what} comes back to it: {fate[n][1]}" if n == ring[0] else f"{what} is in the cycle through {ring[0]}" for n in ring})
                path = path[:at[up]]
            fate.update(dict.fromkeys(path, fate.get(up)))
            said.update(dict.fromkeys(path, fate.get(up) and f"{what} runs into the cycle through {fate[up][0]}"))
        return said
    sup, esc = cycles("supervisor", "supervision"), cycles("escalates_to", "escalation")
    known = set(out) | {s["Service"] for s in services}
    # loops whose readers lead out of the loops (to you, a service or a stranger, flagged on its own); reader -> loops it reads
    reach, reads = {l for l, rs in readers.items() if any(c not in out for c in rs)}, {}
    for l, rs in readers.items():
        for c in rs: reads.setdefault(c, []).append(l)
    todo = list(reach)
    while todo:
        for l in reads.get(todo.pop(), []):
            if l not in reach: reach.add(l); todo.append(l)
    for loop, l in out.items():
        rs = [c for c in readers[loop] if c != loop]
        issues = [f"supervisor {l['supervisor']} is not a loop in the registry" if l["supervisor"] not in {**out, "you": 0, None: 0}
                  else sup[loop]] + ([] if health else [
                  loop in readers[loop] and "Read by names itself",
                  not rs and "nobody reads it",
                  *(f"reader {c} is not a loop, a service or you" for c in rs if c not in known | {"you"}),
                  rs and loop not in reach and "its readers never reach you",
                  l["supervisor"] in out and "you" in rs and f"Read by names you, but {l['supervisor']} supervises it"])
        l["supervisor_issue"] = "; ".join(i for i in issues if i) or None
        project, to = projects[loop], l["escalates_to"]
        issues = [l["role"] not in (None, "chief", "manager") and f"role {l['role']} is neither chief nor manager",
                  l["role"] == "chief" and len(chiefs) > 1 and f"{len(chiefs)} loops have Role chief; the door to you is one loop",
                  l["role"] == "manager" and len(managers[project]) > 1 and f"{project or 'no project'} has {len(managers[project])} managers",
                  l["break_glass"] == "" and "its break-glass row needs a reason",
                  to not in {**out, "you": 0} and f"escalates to {to}, which is not a loop in the registry",
                  to == "you" and chiefs and loop not in chiefs and l["break_glass"] is None
                  and "escalates straight to you; only the chief of staff and break-glass loops may",
                  esc[loop]]
        l["escalation_issue"] = "; ".join(i for i in issues if i) or None
    fan = [] if health else [l for l, rs in readers.items() if "you" in rs]
    warn = [f"you: {len(fan)} loops name you in Read by, more than {FAN_IN}; let a supervisor loop read most of them"] * (len(fan) > FAN_IN)
    loose = list(bad) + said + [f"{who}: break-glass names no loop or service in the registry" for who in reasons if who not in known] + \
            [f"{who}: its break-glass row needs a reason" for who, why in reasons.items() if who in known - set(out) and not why]
    return out, reasons, loose, warn

def snapshot():
    """<out>/cloud.json, written by a model from the claude.ai API, so any shape: (its time, routines by name, tasks by
    id), each item reduced to the fields the builder reads, in the types it reads them as."""
    try: s = json.loads((C["out"] / "cloud.json").read_text(errors="replace"))
    except (OSError, ValueError, RecursionError): s = {}
    s = s if isinstance(s, dict) else {}
    items = lambda key, id: {n: {
        "id": name(r.get("id")), "enabled": bool(r.get("enabled")), "cron": r.get("cron") if isinstance(r.get("cron"), str) else None,
        "next_run_at": when(r.get("next_run_at")), "last_finished_at": when(r.get("last_finished_at")),
        "last_status": None if r.get("last_status") is None else str(r["last_status"]).lower()[:100]}
        for r in (s.get(key) if isinstance(s.get(key), list) else []) if isinstance(r, dict) for n in [name(r.get(id))] if n}
    return when(s.get("at")), items("routines", "name"), items("tasks", "id")

def running(j, l, now):
    """A run launchd started that hasn't ended (j its job, l its ledger summary): since when, and until when a page built now
    may trust that: the run's usual end (now, if that has passed), plus as long again, 30 min at least. Times carry their
    offset, so any reader's clock agrees. {} for anything else."""
    if not (j and j.get("up") is not None and not j["daemon"]): return {}
    since, usual = now - dt.timedelta(seconds=j["up"]), dt.timedelta(seconds=(l or {}).get("usual") or 0)
    return {"running_since": since.astimezone().isoformat(timespec="seconds"),
            "running_until": (max(since + usual, now) + max(usual, dt.timedelta(minutes=30))).astimezone().isoformat(timespec="seconds")}

def running_file(rows, now):
    """<out>/running.js: the loops running now, which a local dashboard.html reloads between builds (dashboard/local.js).
    Written whole and then renamed, so a page never loads half of it."""
    data = json.dumps({"at": now.astimezone().isoformat(timespec="seconds"), "rows": rows}).replace("<", "\\u003c")
    C["out"].mkdir(parents=True, exist_ok=True); tmp = C["out"] / ".running.js.tmp"
    tmp.write_text(f"window.FLEET_RUNNING = {data};\n"); tmp.replace(C["out"] / "running.js")

def live():
    """--running: only who runs now, for the local page between builds. The registry, launchd and the ledger, never git,
    GitHub or a check, so it takes about a second and can run every few seconds."""
    now = clock()
    registry, services, _, _ = tables()
    jobs = fixture_jobs(C["jobs"]) if C["jobs"] else {**launchd_jobs(), **cron_jobs()}
    led = ledger(now)[0]
    if not registry and not services:  # no registry: the build's own names for what it found
        registry, services = discovered(jobs, *snapshot()[1:], led, (now - dt.timedelta(days=7)).isoformat())
    regs = [(r["Loop"], r["Job"]) for r in registry] + [(s["Service"], s["Job"]) for s in services]
    running_file({loop: {**f, "usual_secs": (led.get(loop) or {}).get("usual")} for loop, job in regs if (f := running(jobs.get(job), led.get(loop), now))}, now)

def build():
    now = clock()
    registry, services, glass, bad = tables()
    jobs = fixture_jobs(C["jobs"]) if C["jobs"] else {**launchd_jobs(), **cron_jobs()}
    led, first, by_loop = ledger(now)
    snap_at, routines, tasks = snapshot()
    snap_age_h = (now - snap_at).total_seconds() / 3600 if snap_at else None
    health = not registry and not services  # no registry: show every job's own health, nothing a registry would add
    if health: (registry, services), glass = discovered(jobs, routines, tasks, led, (now - dt.timedelta(days=7)).isoformat()), []
    link, reasons, loose, warn = links(registry, services, glass, bad, health)
    window_from = max(first or now.date().isoformat(), (now - dt.timedelta(days=WINDOW)).date().isoformat())
    rows, claimed = [], set()
    roots = memo_checkouts()

    def iso(t): return t.isoformat(timespec="minutes") if t else None

    # a service is read like a loop (its snapshot, ledger, check and launchd job), with no charter, readers or improver
    as_loop = lambda s: {"Loop": s["Service"], "Job": s["Job"], "Project": "Service", "Schedule": s.get("What it is", ""),
                         "Runtime": {"routine": "cloud", "task": "app", "cron": "cron"}.get(s["Job"].partition(":")[0], "mac")}
    for reg, service in [*((r, False) for r in registry), *((as_loop(s), True) for s in services)]:
        loop, job = reg["Loop"], reg["Job"]
        claimed.add(job)
        kind, _, ref = job.partition(":") if job.startswith(("routine:", "task:")) else ("local", "", job)
        ref = ref or job
        override = not service and re.search(r"`([\d*,\-/ ]+)`", reg.get("Schedule", ""))
        row = {"loop": loop, "project": reg.get("Project", ""), "runtime": reg.get("Runtime", ""), "job": job,
               "schedule": reg["Schedule"] if service else (reg.get("Schedule", "").replace(override.group(0), "") if override else reg.get("Schedule", "")).replace("`", "").strip(" ()"),
               "last_run": None, "result": None, "detail": "", "next_due": None,
               "pass_rate": None, "checks": None, "cost": None, "status": None, "improver": opted_in(reg),
               **({"break_glass": reasons.get(loop)} if service else link[loop])}
        spec, live, j, item = None, True, None, None
        if kind == "local":
            j = jobs.get(ref)
            live = (health and not ref) or bool(j and j["loaded"])  # with no registry, a ledger name is live while it logs
            spec = j and j["spec"]
            if j and j["interval"]: row["next_due"] = every(j["interval"])
        else:
            item = (routines if kind == "routine" else tasks).get(ref)
            live = bool(item and item.get("enabled"))
            if item and item["cron"]: spec = cron_spec(item["cron"])
            if item: row["next_due"] = iso(item["next_run_at"])
            if item and item["last_finished_at"] and loop not in led:
                row["last_run"] = iso(item["last_finished_at"])
                row["result"] = None if item["last_status"] == "running" else "pass" if item["last_status"] == "succeeded" else "fail"
                row["detail"] = f"routine run {item['last_status']}"
        row.update({"charter_paused": False} if service else definitions(reg, kind, ref, item, roots), **job_links(j))
        if override: spec = cron_spec(override.group(1), both=True)
        if spec:  # the next run and the four fires after it, in local time (a routine's or task's cron is in UTC), so a page
            # built hours ago still knows the next run once one has passed. claude.ai's own next run, when it has one, comes first
            utc = kind != "local" and not override
            local = (lambda t: t.replace(tzinfo=dt.timezone.utc).astimezone().replace(tzinfo=None)) if utc else (lambda t: t)
            start = now.astimezone(dt.timezone.utc).replace(tzinfo=None) if utc else now
            known = bool(row["next_due"]) and kind != "local"
            after = dt.datetime.fromisoformat(row["next_due"]) if known else now
            ahead = [t for t, _ in zip((t for t in map(local, fires(spec, start, 1)) if t > after), range(5))]
            if not known: row["next_due"], ahead = (iso(ahead[0]), ahead[1:]) if ahead else (None, ahead)
            row["next_runs"] = " ".join(iso(t) for t in ahead[:4])
        if not spec and not row["next_due"]:
            row["next_due"] = "on event"
        row["cadence"] = (every(j["interval"]) if j and j["interval"] else cadence(spec) if spec
                          else "always on" if j and j["keepalive"] else "at login" if j and j["daemon"] else "on event" if j or kind != "local" else None)
        check = check_of(loop)
        if loop in led:
            l = led[loop]
            row.update(last_run=l["last"][:16], result="pass" if l["last_ok"] else "fail", detail=l["detail"], took=l["secs"],
                       pass_rate=round(l["passes"] / l["total"], 3) if l["total"] else None,
                       checks=f"{l['passes']} of {l['total']}", cost=l["cost"], history=l["history"], runs_day=l["runs_day"])
            if l["spike"]: row.update(spike_cost=l["spike"][0], usual_cost=l["spike"][1])
            if l["chronic"]: row["detail"] = f"{l['fails7']} checks failed. " + row["detail"]
        elif check:  # loops that don't log (cloud routines): the builder runs their plain check
            c = subprocess.run([sys.executable, str(check)], capture_output=True, text=True, errors="replace")
            row["result"] = "pass" if c.returncode == 0 else "fail"
            row["detail"] = clip(c.stdout or c.stderr)
            good(loop, c.returncode == 0, c.stdout + "\n" + c.stderr, now, row["last_run"] and dt.datetime.fromisoformat(row["last_run"]))
        elif j and j.get("exit") is not None:  # nothing logged: launchd's last exit and its log file's time
            row.update(result="pass" if j["exit"] == 0 else "fail", last_run=iso(j["log_at"]),
                       detail=f"last run exited {j['exit']}" + ("; launchd restarted it" if j["running"] else "" if j["log_at"]
                                                       else "; it has no log file, so when it last ran is unknown"))
        elif j and j.get("log_at"):  # cron, or a launchd job running now: no exit code, only the time its output file last changed
            row.update(last_run=iso(j["log_at"]), detail="cron keeps no exit codes; last run is when its output file last changed"
                       if job.startswith("cron:") else "running now; its log last changed at the time shown")
        elif j and j.get("has_log") is False:
            row["detail"] = ("its output file's name is worked out as it runs, so when it last ran is unknown" if j.get("unset") == "$" else
                             f"its output file uses {j['unset']}, which the crontab doesn't set, so when it last ran is unknown" if j.get("unset") else
                             "cron keeps no record of runs: send this line's output to a file (>> file 2>&1) to see when it last ran")
        row.update(running(j, led.get(loop), now))
        if loop in led: row["usual_secs"] = led[loop]["usual"]
        checked = (loop in led and led[loop]["has_checks"]) or bool(check)
        late = False
        if spec and row["last_run"]:
            ran = dt.datetime.fromisoformat(row["last_run"])  # late: 12h past the gap after its last run's fire, so Mon, Thu waits 4 days after a Thursday
            fire = nth(fires(spec, ran + dt.timedelta(hours=1), -1), 0); after = fire and nth(fires(spec, fire, 1), 0)
            usual = led[loop]["gap"] if loop in led and led[loop]["steady"] else dt.timedelta()  # one that steadily logs under half as often as it fires: twice its usual gap
            late = bool(after) and now - ran > max((after - fire) + dt.timedelta(hours=12), 2 * usual if usual > 2 * (after - fire) else dt.timedelta())
        elif j and j["interval"] and row["last_run"]:  # three periods, at least an hour; a job that logs less often than it runs, 1.5 times its usual gap
            usual = led[loop]["gap"] * 1.5 if loop in led else dt.timedelta()
            late = now - dt.datetime.fromisoformat(row["last_run"]) > max(dt.timedelta(seconds=3 * j["interval"]), dt.timedelta(hours=1), usual)
        if item and live and item["next_run_at"] and snap_at and item["next_run_at"] < snap_at - dt.timedelta(hours=1):
            late = True  # claude.ai still had this run due an hour before the snapshot
        if (health or service) and late and j and loop not in led and not check:  # an old log is no proof: scripts often log elsewhere
            row.update(last_run=None, detail="; ".join(filter(None, [row["detail"], f"its log last changed {j['log_at']:%d %b}, so when it last ran is unknown"])))
            late = False
        row["status"] = ("paused" if row.pop("charter_paused")
                         else "stale" if kind != "local" and (snap_age_h is None or snap_age_h > STALE_SNAPSHOT_H)
                         else "missing" if (kind != "local" or service) and not (item or j)
                         else "paused" if not live
                         else "failing" if row["result"] == "fail"
                         else "silent" if late
                         else ("no record" if j and j.get("has_log") is False else "no runs yet") if not row["last_run"] and not row["result"]
                         else "chronic" if loop in led and led[loop]["chronic"]
                         else "healthy" if checked
                         else "no record" if health and j and not row["last_run"]  # an exit code with no time: not on schedule
                         else "ran" if health
                         else "no check")
        if service and row["status"] in ("healthy", "no check", "ran", "no runs yet", "no record"): row["status"] = "service"
        if row["status"] in ("paused", "missing"): row["next_due"] = row["next_runs"] = None  # it won't run
        if row["status"] == "missing": row["detail"] = (f"nothing on this machine runs a job named '{job}'" if kind == "local" else
                                                        f"no {kind} named {ref} in the claude.ai snapshot: deleted or renamed there?")
        rows.append(row)

    for label, j in jobs.items():
        if label in claimed or j["vendor"] or not j["loaded"]: continue
        runtime = "cron" if label.startswith("cron:") else "mac"
        if j["oneoff"]:
            rows.append({"loop": label, "project": "One-off", "runtime": runtime, "job": label, "status": "one-off", "cadence": "one-off", **job_links(j),
                         "next_due": iso(nth(fires(j["spec"], now, 1, days=400), 0)), "schedule": "yearly, unless it removes itself after it runs"})
            continue
        rows.append({"loop": label, "project": "Unregistered", "runtime": runtime, "job": label, "status": "unregistered", **job_links(j),
                     "next_due": iso(nth(fires(j["spec"], now, 1), 0)) if j["spec"] else None,
                     "schedule": ("crontab line" if runtime == "cron" else "launchd job") + " in no registry or services row"})
    for name, r in routines.items():
        if f"routine:{name}" not in claimed and r.get("enabled") and (r.get("cron") or r.get("last_finished_at")):
            rows.append({"loop": name, "project": "Unregistered", "runtime": "cloud", "job": f"routine:{name}",
                         "status": "unregistered", "schedule": r.get("cron") or "on event"})
    for tid, t in tasks.items():
        if f"task:{tid}" not in claimed and t.get("enabled"):
            rows.append({"loop": tid, "project": "Unregistered", "runtime": "app", "job": f"task:{tid}",
                         "status": "unregistered", "schedule": t.get("cron") or ""})
    names = {r["loop"].lower() for r in rows}
    week = (now - dt.timedelta(days=7)).isoformat()
    # a loop that last ran before the registry's last edit is retired, as the heartbeat reads it
    edited = dt.datetime.fromtimestamp(C["registry"].stat().st_mtime).isoformat() if C["registry"].is_file() else ""
    for loop, l in led.items():
        if loop == "adhoc" and l["last"] >= week:  # the kit's name for a run with no loop name: a run by hand, not a loop
            rows.append({"loop": loop, "project": "One-off", "runtime": "?", "job": loop, "status": "one-off", "cadence": "one-off",
                         "last_run": l["last"][:16], "cost": l["cost"], "schedule": "runs by hand, logged with no loop name"})
        elif loop.lower() not in names and l["last"] >= max(week, edited):
            rows.append({"loop": loop, "project": "Unregistered", "runtime": "?", "job": "", "status": "unregistered",
                         "last_run": l["last"][:16], "schedule": "logs to the ledger with no registry row"})
    of = scoping(registry)
    for r in rows: r.update(scope=of(r["project"])[1])
    changes, by, today = improvements({r["loop"]: r.get("scope") or "General" for r in rows}), checks(), now.date().isoformat()
    ours = set() if health else {g["Loop"] for g in registry}
    for r in rows:  # every registered loop's KPI, read from its checks at each build
        if r["loop"] in ours:
            k = kpi(r["loop"], by.get(r["loop"], []), changes, today, r["improver"], r["floor"], r["target"])
            r.update({col: k.get(key) for key, col in KPI.items()})
    met = {}  # the Targets each loop met, from the ledger fleet/ratchet.py --record appends to, oldest first
    for a in map(json.loads, filter(str.strip, lines(C["achievements"]))): met.setdefault(a["loop"], []).append(a)
    for r in rows:  # its impact, linked to its report of that day
        i = r["loop"] in ours and impact(by.get(r["loop"], []), now)
        if not i: continue
        best, since, missed = i
        day = lambda c: c and c["at"].date().isoformat()
        folder = r.get("reports_dir")
        r.update(impact=best and best["impact"][:200], impact_tier=best and best["impact_tier"], impact_at=day(best),
                 impact_link=best and folder and f"{day(best)}.md" in dated(folder) and where(folder / f"{day(best)}.md") or None,
                 impact_since=day(since), missed=missed and missed["impact"][:200], missed_at=day(missed), impact_known=True)
    qs = qualities()
    for r in rows:  # its latest Quality, when a rubric grades its output
        q = (qs.get(r["loop"]) or [None])[-1]
        r.update(quality=q and q["quality"], quality_bar=q and q.get("bar"), quality_failed=q and ", ".join(q.get("failed") or []) or None,
                 quality_advisory=q and ", ".join(q.get("advisory") or []) or None, quality_as_of=q and q["at"].date().isoformat(),
                 quality_rubric=q and q.get("rubric"))
    rubs = frictions(1)
    for r in rows:  # its latest 1% line, the run's own word on what slowed it down
        f = rubs.get(r["loop"], [None])[0]
        r.update(friction=f and f["text"], friction_at=f and f["date"][:16])
    products, lost = C.get("products", {}), []  # what the first screen leads with, in your order: each project's one number, `{}` in its words
    for p, say in products.items():
        mine = [r for r in rows if r["project"] == p]
        r = say and next((r for r in mine if r["loop"] == say.get("loop")), None)
        if r and say.get("number", "").count("{}") == 1: r["headline"] = say["number"]
        elif not mine: lost.append(f"{p}: a product in fleet.json, but no loop has that project")
        elif say: lost.append(f"{p}: its product number in fleet.json needs a loop of that project and words with one {{}}")
    said = talk(rows, now)
    heavy = weight(rows)
    keys = ["loop", "project", "scope", "runtime", "job", "schedule", "cadence", "status", "last_run", "result", "detail",
            "next_due", "next_runs", "took", "usual_secs", "running_since", "running_until", "pass_rate", "checks", "cost", "spike_cost", "usual_cost", "history", "runs_day", "read_by", "supervisor", "supervisor_issue",
            "role", "parent", "delivers_to", "escalates_to", "escalates_default", "break_glass", "escalation_issue", "improver", "moves", "branch", "handle", "stands", "name", "avatar", "look",
            "charter", "orders", "prompt", "runner", "report", "log", "mission", "floor", "target", "next_check", "friction", "friction_at",
            "quality", "quality_bar", "quality_failed", "quality_advisory", "quality_as_of", "quality_rubric", "impact", "impact_tier", "impact_at", "impact_link", "impact_since", "missed", "missed_at", "impact_known", "headline", *KPI.values()]
    rows = [{k: r.get(k) for k in keys} for r in rows]
    for r in rows:  # and each as a line, newest first, `checkpoint | target | Good`, since cells are scalars
        r["achievements"] = "\n".join(f"{a['checkpoint']} | {a['target']} | {a['value']}" for a in reversed(met.get(r["loop"], []))) or None

    meta = [{"label": "Built", "value": now.isoformat(timespec="minutes")},
            {"label": "Mode", "value": "health" if health else "fleet"},
            {"label": "Pass rate and cost window", "value": f"{window_from} to {now.date()}" + (f" (the ledger starts {first})" if first else " (no ledger yet)")},
            {"label": "Routine snapshot", "value": snap_at.isoformat() if snap_at else "none"},
            {"label": "Cost", "value": "Claude API-equivalent estimate from the ledger; loops that don't run through claude-run aren't metered"},
            {"label": "Refresh", "value": C["refresh"]},
            {"label": "Registry", "value": None if health else str(C["registry"]).replace(str(Path.home()), "~")},
            {"label": "Builder", "value": str(Path(__file__).resolve()).replace(str(Path.home()), "~")},
            {"label": "uid", "value": str(os.getuid())}, {"label": "Notes to", "value": (C.get("notes") or {}).get("to")},
            {"label": "Products", "value": json.dumps(list(products))}, *evals()]
    items = waiting(now, of, loose + warn + lost)
    write("loops", rows, meta)
    write("waiting", items, meta[:1])
    write("changes", changes, meta[:1])
    asked, prompts, why = questions()
    if why: print(f"questions: {why}", file=sys.stderr)
    write("questions", asked, meta[:1] + prompts)
    heard = (said, meta[:1] + [{"label": "Window", "value": f"{C['talk'].get('days', 14)} days"}])
    write("talk", *heard)
    write("weight", heavy, meta[:1])
    placed = {r["loop"]: (r["project"], r["scope"]) for r in rows}
    spent = spend(by_loop, now, lambda loop: placed.get(loop, ("One-off" if loop == "adhoc" else "Unregistered", "General")))
    write("costs", spent, meta[:1])
    health_rows = [] if health else code(rows, now)
    write("code", health_rows, meta[:1])
    html(rows, items, meta, "Loop health" if health else "Loop fleet", changes, (asked, meta[:1] + prompts), heard, spent, health_rows)
    running_file({r["loop"]: {k: r[k] for k in ("running_since", "running_until", "usual_secs")} for r in rows if r.get("running_since")}, now)
    return rows

# --- what loops say to each other

TALK = ("at", "kind", "from", "to", "loop", "text", "detail", "read_date", "link", "prs", "scope")
DAY = re.compile(r"\d{4}-\d\d-\d\d")

DETAIL = 6000  # the most of a feed line's detail kept

def plain(text, cap=200):
    """One line of markdown as text: links to their words, no emphasis or code marks, cut at a word."""
    t = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text)
    t = " ".join(re.sub(r"\*\*|__|`", "", t).split())
    return t if len(t) <= cap else t[:cap].rsplit(" ", 1)[0] + "…"

def tables_in(md):
    """Every table in a file, as (headers in lower case, rows of cells), with or without the pipes at either end."""
    out, cur = [], []
    for l in md.split("\n") + [""]:
        if "|" in l and l.strip(): cur.append(cells(l, outer=l.lstrip().startswith("|"))); continue
        if len(cur) > 2 and set(cur[1]) <= {c for c in cur[1] if re.fullmatch(r":?-+:?", c)}: out.append(([h.lower() for h in cur[0]], cur[2:]))
        elif len(cur) > 1 and [h.lower() for h in cur[0]][:3] == ["date", "why", "by"]: out.append((["date", "why", "by"], cur[1:]))
        cur = []
    return out

@functools.cache
def gist(path):
    """A report's gist, up to 3 lines: the top-level items of its TL;DR or Summary section, or that section's first
    paragraph, or a bold **TL;DR:** line, else the file's first top-level items or paragraph. Front matter, rules and
    checkboxes left out."""
    md = re.sub(r"\A---\n.*?\n---\n", "", read(path), flags=re.S)
    def lines_of(text):
        items = [m.group(1) for m in re.finditer(r"^(?:[-*+]|\d+[.)])\s+(?:\[[ xX]\]\s+)?(\S.*)$", text, re.M) if not re.fullmatch(r"[-*_ ]+", m.group(0))]
        para = next((" ".join(p.split()) for p in re.split(r"\n\s*\n", text) if p.strip() and not re.match(r"\s*(?:#|[-*+]\s|\d+[.)]\s|[-*_ ]{3,}$|<!--)", p)), None)
        return [plain(t, DETAIL) for t in items or ([para] if para else [])][:3]
    for sec in re.split(r"^(?=#{1,4} )", md, flags=re.M):
        if re.match(r"#{1,4} [\d. ]*(?:tl;? ?dr|summary)\b", sec, re.I) and (g := lines_of(sec.split("\n", 1)[-1])): return tuple(g)
    bold = re.search(r"^\*\*(?:tl;? ?dr|summary):?\*\*:?\s*(\S.*)$", md, re.I | re.M)
    return (plain(bold.group(1), DETAIL),) if bold else tuple(lines_of(re.sub(r"^#{1,6} .*$", "", md, flags=re.M)))

def items_under(md, heading):
    """The bullets and numbered items under every heading that matches, numbering before the heading's words allowed."""
    found = []
    for sec in re.split(r"^(?=#{1,4} )", md, flags=re.M):
        if re.match(rf"#{{1,4}} [\d. ]*(?:{heading})", sec, re.I):
            found += [plain(m.group(1), DETAIL) for m in re.finditer(r"^\s*(?:[-*]|\d+[.)])\s+(\S.*)$", sec.split("\n", 1)[-1], re.M)]
    return found

def commits(path, since):
    """(time, subject, link) of each commit to a file on its repo's default branch since a date."""
    g = on_github(path, fresh=True)
    if not g: return []
    out = []
    for l in git(path.parent, "log", g[1], f"--since={since}", "--format=%H%x09%cI%x09%s", "--", f":(top){g[2]}").splitlines():
        sha, t, subject = l.split("\t", 2)
        out.append((when(t).isoformat(timespec="minutes"), subject, f"https://github.com/{g[0]}/commit/{sha}"))
    return out

names = lambda cell: [n for n in (cell or "").split(", ") if n]

REF, REPO = re.compile(r"(?<![\w/.&-])#(\d+)\b"), re.compile(r"https://github\.com/([\w.-]+/[\w.-]+)/")

def pr_states(repo, numbers):
    """owner/name -> {number: open, draft, merged or closed} for the numbers that are its PRs, in one GitHub query;
    {} without gh. A number that is an issue or nothing comes back empty and is left out."""
    if not GH or not numbers: return {}
    owner, name = repo.split("/")
    q = " ".join(f"n{n}: issueOrPullRequest(number: {n}) {{ ... on PullRequest {{ state isDraft }} }}" for n in numbers)
    try:
        res = subprocess.run([GH, "api", "graphql", "-f", f'query=query {{ repository(owner: "{owner}", name: "{name}") {{ {q} }} }}'],
                             capture_output=True, text=True, timeout=60)
        found = json.loads(res.stdout)["data"]["repository"] or {}
    except (subprocess.TimeoutExpired, ValueError, KeyError, TypeError): return {}
    return {int(k[1:]): "draft" if p["isDraft"] and p["state"] == "OPEN" else p["state"].lower() for k, p in found.items() if p and p.get("state")}

def with_prs(said):
    """Each line's bare #N refs, read against the GitHub repo its link is in, as `owner/name#N:state` cells, PRs only."""
    want = {}
    for e in said:
        src, r = e.pop("src"), REPO.match(e["link"] or "")
        e["prs"] = r and [(r.group(1), int(n)) for n in dict.fromkeys(REF.findall(src))]
        for repo, n in e["prs"] or []: want.setdefault(repo, set()).add(n)
    state = {repo: pr_states(repo, sorted(ns)) for repo, ns in want.items()}
    for e in said:
        e["prs"] = " ".join(f"{repo}#{n}:{state[repo][n]}" for repo, n in e["prs"] or [] if n in state[repo]) or None
    return said

def talk(rows, now):
    """What loops tell each other, read where they already write it: each loop's Orders (its standing orders, and the
    Changes lines its supervisor adds), commits to its charter on its default branch (its rules changing), each dated report in the window with its gist, the Escalations and Orders requests of its latest report, and the logs and files
    `talk` in fleet.json names: JSON-lines logs of sent messages ({date, subject, and from or loop, to}) and files whose
    commits are the news (a queue). A sender named by its job label is shown as its loop; one nothing names stays unknown. One line each, newest first,
    within `talk.days` (14); standing orders carry no date and come last. Its detail is what that line leaves out, to read on a
    click: a sent message's body, or the whole of a line cut short. Loops that share a charter or Orders file
    share its lines: one row, sent to all of them."""
    cfg = C["talk"]
    since = (now - dt.timedelta(days=cfg.get("days", 14))).date().isoformat()
    loops = {r["loop"]: r for r in rows if r.get("orders_file") or r.get("report_file") or r.get("charter")}
    alias = {r["job"]: r["loop"] for r in rows if r.get("job")}
    scope = lambda *names: next((loops[n]["scope"] for n in names if n in loops), "General")
    said, week = [], (now - dt.timedelta(days=6)).date().isoformat()
    full = lambda src, text: (t := plain(src, DETAIL)) != text and t or None
    add = lambda src=None, **e: said.append({k: e.get(k) for k in TALK} | {"scope": scope(e.get("loop"), e.get("from"), e.get("to")),
                                                                         "detail": e.get("detail") or full(src or e["text"], e["text"]), "src": src or e["text"]})
    for loop, r in loops.items():
        if r.get("orders_file"):
            md = read(r["orders_file"])
            for head, body in tables_in(md):
                if head[0] == "order":
                    due = next((i for i, h in enumerate(head) if "read" in h), None)
                    for c in body:
                        d = due is not None and due < len(c) and DAY.search(c[due])
                        add(kind="order", to=loop, loop=loop, **{"from": r.get("supervisor") or "you"}, text=plain(c[0], 140), src=c[0],
                            read_date=d and d.group(0), link=r["orders"])
                elif head[:3] == ["date", "why", "by"]:
                    for c in body:
                        if DAY.fullmatch(c[0]) and c[0] >= since and len(c) > 2:
                            add(kind="change", at=c[0], to=loop, loop=loop, **{"from": c[2] or None}, text=plain(c[1]), src=c[1], link=r["orders"])
        if r.get("charter_file"):
            for t, subject, url in commits(r["charter_file"], since):
                add(kind="rule", at=t, to=loop, loop=loop, text=plain(subject), src=subject, link=url)
        f = r.get("report_file")
        # each dated report of the last 7 days for Review, with its gist to read on the page without opening it; loops that
        # share a folder each keep theirs (the page shows one), the files read once. The latest's escalations and requests too
        for n in [n for n in dated(f.parent) if re.fullmatch(r"\d{4}-\d\d-\d\d\.md", n) and n[:10] >= max(since, week)] if f else []:
            add(kind="report", at=n[:10], loop=loop, to=r.get("read_by"), text=f"{n[:10]} report", detail="\n".join(gist(f.parent / n)) or None,
                link=where(f.parent / n), **{"from": loop})
        if f and DAY.search(f.name) and DAY.search(f.name).group(0) >= since:
            day, md = DAY.search(f.name).group(0), read(f)
            for t in items_under(md, "escalat"):
                add(kind="escalation", at=day, loop=loop, to=r.get("escalates_to") or "you", text=plain(t), src=t, link=r["report"], **{"from": loop})
            for t in items_under(md, "orders? requests?"):
                add(kind="request", at=day, loop=loop, to=r.get("supervisor"), text=plain(t), src=t, link=r["report"], **{"from": loop})
    for log in cfg.get("logs", []):
        for l in lines(Path(log["path"]).expanduser()):
            try: m = json.loads(l)
            except (ValueError, RecursionError): continue
            t = isinstance(m, dict) and when(m.get("date"))
            if t and t.date().isoformat() >= since and name(m.get("subject")):
                sender = name(m.get("from")) or name(m.get("loop"))
                sender, about = alias.get(sender, sender), name(m.get("about"))
                add(kind="note" if about else log.get("kind", "message"), at=t.isoformat(timespec="minutes"), to=name(m.get("to")) or log.get("to"),
                    loop=next((x for x in (about, sender) if x in loops), None), text=plain(str(m["subject"])), src=str(m["subject"]),
                    detail="\n\n".join(filter(None, (full(str(m["subject"]), plain(str(m["subject"]))), str(m.get("body") or "").strip())))[:DETAIL] or None, link=name(m.get("link")) or log.get("link"), **{"from": sender})
    for h in cfg.get("history", []):
        f = Path(h["path"]).expanduser()
        if not f.is_file(): continue
        for l in git(f.parent, "log", f"--since={since}", "--format=%cI%x09%s", "--", f.name).splitlines():
            t, _, subject = l.partition("\t")
            add(kind=h.get("kind", "update"), at=when(t).isoformat(timespec="minutes"), to=h.get("to"), text=plain(subject), src=subject, link=h.get("link"))
    one = {}
    for e in said:
        k = (e["kind"], e["at"], e["from"], e["text"], e["link"])
        if k in one and e["to"]: one[k]["to"] = ", ".join(dict.fromkeys(names(one[k]["to"]) + names(e["to"])))
        else: one.setdefault(k, e)
    return sorted(with_prs(list(one.values())), key=lambda e: (e["at"] is not None, e["at"] or ""), reverse=True)

# --- what waits on you

def short(text, cap=72):
    """A scannable title: parentheticals and trailing dates out, cut at the first clause break, then at a word."""
    t = re.sub(r"\s*\([^)]*\)", "", text).strip()
    t = re.sub(r"\s*By \d{4}-\d{2}-\d{2}\.?$", "", t)
    t = re.split(r"; | — |\. (?=[A-Z])|(?<=\?) ", t)[0].rstrip(".")
    head = t.split(": ", 1)[0]
    t = head if len(head) >= 15 and head != t else t
    return t if len(t) <= cap else t[:cap].rsplit(" ", 1)[0] + "…"

@functools.cache
def checkouts(owner, roots):
    """Repo name -> its checkouts, for the GitHub repos (of owner, when given) under the roots."""
    seen = {}
    for root in (Path(r).expanduser() for r in roots):
        for g in root.glob("**/.git"):
            if "node_modules" in g.parts or len(g.relative_to(root).parts) > 5: continue
            url = subprocess.run(["git", "-C", str(g.parent), "remote", "get-url", "origin"], capture_output=True, text=True).stdout.strip()
            m = re.search(rf"github\.com[:/]{re.escape(owner) if owner else '[^/]+'}/([^/.]+)", url)
            if m: seen.setdefault(m.group(1), []).append(g.parent)
    return seen

def memo_items(owner, repo, path, cfg):
    """Open decisions in a checkout's docs/ and bets/ on its default branch: bullets under a `decisions` heading (closed once
    every `**Decision:**` line is filled), and table rows whose last cell is the `awaiting` status."""
    heading, awaiting = cfg.get("decisions", "Founder decisions"), cfg.get("awaiting", "Awaiting founder")
    subprocess.run(["git", "-C", str(path), "fetch", "-q", "origin"], capture_output=True)
    ref = git(path, "symbolic-ref", "--short", "refs/remotes/origin/HEAD") or "origin/main"
    hits = subprocess.run(["git", "-C", str(path), "grep", "-l", "-i", "-e", heading, "-e", awaiting, ref, "--", "docs", "bets"],
                          capture_output=True, text=True).stdout.split()
    items = []
    for hit in hits:
        file = hit.split(":", 1)[1]
        text = re.sub(r"^```.*?^```", "", subprocess.run(["git", "-C", str(path), "show", hit], capture_output=True, text=True, errors="replace").stdout,
                      flags=re.M | re.S)  # templates in fenced blocks aren't open decisions
        link = f"https://github.com/{owner}/{repo}/blob/{ref.split('/', 1)[1]}/{file}"
        src = {"kind": "Memo decision", "tag": "Decision", "source": f"{repo} · {Path(file).stem}", "where": f"{repo}/{file}", "link": link, "repo": repo}
        sec = re.search(rf"^#+ {re.escape(heading)}\s*\n(.*?)(?=^#|\Z)", text, re.M | re.S | re.I)
        decisions = re.findall(r"\*\*Decision:\*\*[ \t]*(.*)", text)  # a blank one is open
        answered = decisions and all(d.strip() and d.strip() != "approve / reject / defer" for d in decisions)
        for line in (sec.group(1).splitlines() if sec and not answered else []):
            if line.lstrip().startswith(("- ", "* ")):
                item = line.lstrip()[2:].strip()
                due = re.search(r"\bBy (\d{4}-\d{2}-\d{2})", item)
                items.append({**src, "item": item, "due": due.group(1) if due else None, "since": added(path, file, item, ref)})
        rows = [l.strip("| ").split("|")[0].strip().replace("`", "") for l in text.splitlines()
                if l.startswith("|") and re.search(rf"\|\s*{re.escape(awaiting)}\s*\|?\s*$", l, re.I)]
        if rows:
            items.append({**src, "title": f"{len(rows)} items in {Path(file).stem} await your call",
                          "item": f"{len(rows)} rows awaiting your call: " + "; ".join(rows),
                          "action": "mark each row's decision", "due": None, "since": min(filter(None, (added(path, file, r, ref) for r in rows)), default=None)})
    return items

def added(path, file, text, ref="HEAD"):
    """The day the oldest commit on ref that adds text to file landed (YYYY-MM-DD), or None. Matches the first 40 characters,
    so a later edit to the item's tail keeps its date."""
    days = git(path, "log", ref, "--format=%as", "--reverse", "-S", text[:40], "--", file).split()
    return days[0] if days else None

def queue_cells(line):
    """A queue line's 7 cells; [] for a dated line without them; None for prose, the header or a separator."""
    f = cells(line, outer=False)
    f = f[1:-1] if len(f) == 9 and not f[0] and not f[-1] else f  # written as a markdown table
    if len(f) != 7 and not re.match(r"\|?\s*\d{4}-\d\d-\d\d", line.strip()) or f[0].lower() == "due": return None
    return f if len(f) == 7 else []

# What the dashboard can do to a queue line you own, which it names by the sha256 of the line as written
ACTS, APPLY_CAP, NOTE_MAX = ("dismiss", "extend"), 20, 2000  # and "loop" (a loop's name and face) and "note" (yours on a loop): action_ok
line_key = lambda line: hashlib.sha256(line.strip().encode()).hexdigest()

def waiting(now, of, issues=()):
    """Everything waiting on you, what's wrong in the registry too."""
    cfg = C["waiting"]
    items = [{"kind": "Registry", "source": "Registry", "tag": "To do", "item": i, "action": "fix the registry", "where": "registry",
              "due": None} for i in issues]
    q, first = cfg.get("queue"), cfg.get("first", ["security"])  # the queue kinds the first screen puts before the rest, most pressing first
    for line in lines(Path(q["path"]).expanduser()) if q else []:
        f = queue_cells(line)
        if f is None: continue
        if not f:
            items.append({"kind": "Queue", "source": "Queue", "tag": "To do", "title": "A queue line that can't be read",
                          "item": line.strip(), "action": "give it the 7 cells (a | in a cell is \\|)", "where": "queue",
                          "link": q.get("link"), "due": None})
        elif f[3].lower() == q["owner"].lower():
            items.append({"kind": "Queue", "source": "Queue", "item": f[2], "action": f[4], "where": f"queue ({f[1]})",
                          "tag": "Decision" if f[1] == "decision" or f[4].lower().startswith(("decide", "pick")) else "To do",
                          "link": q.get("link"), "due": f[0], "key": line_key(line), "acts": " ".join(ACTS),
                          "since": added(Path(q["path"]).expanduser().parent, Path(q["path"]).name, f[2]),
                          "rank": first.index(f[1]) if f[1] in first else None})
    gh = cfg.get("github")
    if gh and GH:
        res = subprocess.run([GH, "search", "prs", "--owner", gh["owner"], "--label", gh.get("label", "founder"), "--state", "open",
                              "--json", "repository,number,title,createdAt,url", "--limit", "100"], capture_output=True, text=True)
        for p in json.loads(res.stdout) if res.returncode == 0 else []:
            items.append({"kind": "PR", "tag": "PR review", "source": f"{p['repository']['name']}#{p['number']}",
                          "item": p["title"], "action": "review: merge or close",
                          "where": f"{p['repository']['nameWithOwner']}#{p['number']}", "link": p["url"], "due": None,
                          "repo": p["repository"]["name"],
                          "since": p["createdAt"][:10]})
        if gh.get("memo_roots"):
            for repo, paths in sorted(checkouts(gh["owner"], tuple(gh["memo_roots"])).items()):
                items += memo_items(gh["owner"], repo, paths[0], gh)
    keys = ["title", "tag", "source", "kind", "item", "action", "where", "link", "due", "since", "key", "acts", "rank"]
    return sorted(({**{k: i.get(k) for k in keys}, "title": i.get("title") or short(i["item"]),
                    **dict(zip(("project", "scope"), of(i.get("repo"))))} for i in items),
                  key=lambda i: (i["due"] or "9999", i["kind"]))

# --- apply: the dashboard's actions on the queue and the registry

def check(md=None):
    """What `--check` fails on, for the registry file or the text `md`, and its warnings."""
    registry, services, glass, bad = tables(md)
    loops, _, loose, warn = links(registry, services, glass, bad)
    issues = [f"{loop}: {i}" for loop, l in loops.items() for i in (l["supervisor_issue"], l["escalation_issue"]) if i] + loose \
             or ([] if registry else [f"no Registry rows in {C['registry']}"])
    return issues, warn

def recast(text, loop, values, rename=None):
    """The registry text with the Registry row whose Loop is `loop` set to `values` ({column: cell}), adding a column the
    table lacks at its end, and, with `rename` (old, new), each Read by, Supervisor, Escalates to and break-glass Who that
    names the old handle naming the new one (Parent and Delivers to too). None when no row is that loop. Rows it touches are written out again, | in a
    cell as \\|; the rest stay as written."""
    out, hit = text.split("\n"), []
    def edit(heading, fn, add=()):
        at = next((i for i, l in enumerate(out) if f"## {heading}" in l), None)  # as table() finds it
        start = next((i for i in range(at + 1, len(out)) if out[i].startswith("|")), None) if at is not None else None
        if start is None: return
        end = start
        while end < len(out) and out[end].startswith("|"): end += 1  # the first table under the heading, every row of it
        if end - start < 2: return
        head = cells(out[start])
        for col in add:
            if col not in head: head.append(col); out[start + 1] = out[start + 1].rstrip() + "---|"; out[start] = "| " + " | ".join(head) + " |"
        for i in range(start + 2, end):
            c = cells(out[i]); c += [""] * (len(head) - len(c)); r = dict(zip(head, c)); new = fn(dict(r))
            if new != r: out[i] = "| " + " | ".join(new[h].replace("|", "\\|") for h in head) + " |"
    same = lambda x: rename[1] if rename and x.strip().lower() == rename[0] else x.strip()
    refs = lambda r, cols: {**r, **{c: ", ".join(map(same, r[c].split(","))) for c in cols if r.get(c)}}
    def row(r):
        if r.get("Loop") == loop: r.update(values); hit.append(1)
        return refs(r, ("Parent", "Read by", "Checked by", "Supervisor", "Escalates to", "Delivers to"))
    edit("Registry", row, values)
    if rename: edit("Break-glass", lambda r: refs(r, ("Who",)))
    return "\n".join(out) if hit else None

def action_ok(a):
    """An action row as the page writes it: these fields and no others, each of its kind. A loop action's key is the Loop
    it renames; its name, handle, avatar and, when the page sends it, stands (its handle's Stands for) are what the row
    should read, a blank one clearing its cell. A note's key is
    the Loop it is about and its text what you wrote."""
    if isinstance(a, dict) and a.get("action") == "note":
        return set(a) == {"id", "key", "action", "at", "text"} and all(isinstance(v, str) for v in a.values()) \
            and bool(re.fullmatch(r"[A-Za-z0-9_.-]+", a["key"]) and when(a["at"]) and 0 < len(a["text"].strip()) <= NOTE_MAX)
    if isinstance(a, dict) and a.get("action") == "loop":
        return set(a) - {"stands"} == {"id", "key", "action", "at", "name", "handle", "avatar"} and all(isinstance(v, str) for v in a.values()) \
            and bool(re.fullmatch(r"[A-Za-z0-9_.-]+", a["key"]) and when(a["at"]) and NAME.fullmatch(a["name"]) and STANDS.fullmatch(a.get("stands", ""))
                     and re.fullmatch(r"(?:[a-z][a-z0-9-]{1,23})?", a["handle"]) and AVATAR.fullmatch(a["avatar"]))
    if not isinstance(a, dict) or set(a) != {"id", "key", "action", "at"} | ({"to"} if a.get("action") == "extend" else set()): return False
    if not all(isinstance(v, str) for v in a.values()) or a["action"] not in ACTS or not re.fullmatch(r"[0-9a-f]{64}", a["key"]) or not when(a["at"]): return False
    try: return a["action"] == "dismiss" or bool(re.fullmatch(r"\d{4}-\d\d-\d\d", a["to"]) and dt.date.fromisoformat(a["to"]))
    except ValueError: return False

def apply(actions):
    """The dashboard's actions, oldest first and at most APPLY_CAP a run. A queue action names a line you own by its key,
    the sha256 of the line: extend rewrites the line's due cell; dismiss moves it to DONE.md beside it as dropped, which
    the chief's counts skip. A key no line has is stale, never matched loosely. A loop action names a registry row by its
    Loop and sets its Name, Handle, Avatar and any Stands for, carrying a new handle into the cells that named the old one; one that would
    give `--check` an issue it hasn't now is invalid, and the row stays as it was. A note names a registry loop and is left,
    from you and about that loop, in the inbox of the loop `notes.to` names (its supervisor, who decides what it becomes),
    with `notes.wake` (default the kit's), which never starts it; one wake refuses is left out of the result, so it waits
    for the next run. Inside the ops-git lock of the repo that
    holds the queue (else the registry): pull, apply, commit the files, push. Returns {id: {status, at}}, with key, action
    and the values for a well-formed action, or None when the repo couldn't be brought up to date, so nothing is applied."""
    q = C["waiting"].get("queue")
    todo = sorted((a for a in actions if isinstance(a, dict) and isinstance(a.get("id"), str)), key=lambda a: (str(a.get("at")), a["id"]))[:APPLY_CAP]
    if not todo: return {}
    reg = Path(C["registry"]).expanduser()
    path = Path(q["path"]).expanduser() if q else reg; done = Path(q.get("done", path.parent / "DONE.md")).expanduser() if q else None
    git = lambda *a: subprocess.run(["git", "-C", str(path.parent), *a], capture_output=True, text=True)
    top = git("rev-parse", "--show-toplevel").stdout.strip()
    synced = bool(top and git("remote").stdout.strip())
    if synced:  # the lock ops-git and the kit's heartbeat take, waiting up to 3 minutes for whoever has it
        lock = (path.parent / git("rev-parse", "--git-path", "ops-git.lock").stdout.strip()).open("a")
        for _ in range(180):
            try: fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB); break
            except BlockingIOError: time.sleep(1)
        else: return print("apply: the ops-git lock stayed taken for 3 minutes", file=sys.stderr)
        if any((path.parent / git("rev-parse", "--git-path", r).stdout.strip()).exists() for r in ("rebase-merge", "rebase-apply")):
            return print("apply: a rebase is open in the queue repo, left alone", file=sys.stderr)
        b, head = git("branch", "--show-current").stdout.strip(), git("rev-parse", "HEAD").stdout.strip()  # the tracking ref, not FETCH_HEAD, as ops-git pulls
        if git("fetch", "-q", "origin", b).returncode or git("rebase", "-q", "--autostash", f"origin/{b}").returncode:
            git("rebase", "--abort"); return print("apply: couldn't bring the queue repo up to date", file=sys.stderr)
        if git("ls-files", "-u").stdout:  # pulled, but local edits clash with it: put the tree back as it was, as the heartbeat does
            git("reset", "-q", "--hard", head); git("stash", "pop", "-q")
            return print("apply: local edits to the queue repo clash with the remote, left as they were", file=sys.stderr)
    # the registry is changed only inside the repo the lock and the pull cover
    here = not synced or reg.resolve().is_relative_to(Path(top).resolve())
    if not here and any(isinstance(a, dict) and a.get("action") == "loop" for a in todo):
        print(f"apply: the registry is outside {top}, so loop actions are left invalid", file=sys.stderr)
    text = path.read_bytes().decode("utf-8").split("\n") if q else []  # strict: a file that doesn't decode is never rewritten
    md = reg.read_bytes().decode("utf-8") if reg.exists() else None
    stamp, out, gone, renamed, notes = clock().astimezone().isoformat(), {}, [], False, C.get("notes")
    for a in todo:
        if not action_ok(a) or a["action"] == "loop" and not (here and md is not None) or a["action"] == "note" and not (notes and md is not None):
            out[a["id"]] = {"status": "invalid", "at": stamp}; continue
        if a["action"] == "note":
            if not any(r["Loop"] == a["key"] for r in tables(md)[0]): out[a["id"]] = {"status": "stale", "at": stamp, "key": a["key"], "action": "note"}; continue
            run = subprocess.run([str(Path(notes.get("wake", C["kit"] / "bin/wake")).expanduser()), notes["to"], plain(a["text"], 120), a["text"].strip()],
                                 env={**os.environ, "WAKE_FROM": "you", "WAKE_ABOUT": a["key"], "WAKE_START": "0"}, capture_output=True, text=True)
            if run.returncode: print(f"apply: note on {a['key']} not left: {run.stderr.strip()[-200:]}", file=sys.stderr)
            else: out[a["id"]] = {"status": "applied", "at": stamp, "key": a["key"], "action": "note"}
            continue
        if a["action"] == "loop":
            row = next((r for r in tables(md)[0] if r["Loop"] == a["key"]), None)
            old = (row or {}).get("Handle", "").strip().lower()
            new = row and recast(md, a["key"], {"Name": a["name"], "Handle": a["handle"], "Avatar": a["avatar"], **({"Stands for": a["stands"]} if "stands" in a else {})},
                                 (old, a["handle"] or a["key"]) if old and old != a["handle"] else None)
            status = "stale" if new is None else "invalid" if set(check(new)[0]) - set(check(md)[0]) else "applied"
            out[a["id"]] = {"status": status, "at": stamp, **{k: a[k] for k in ("key", "action", "name", "handle", "avatar", "stands") if k in a}}
            if status == "applied": md, renamed = new, True
            continue
        n = next((i for i, line in enumerate(text) if line_key(line) == a["key"] and (f := queue_cells(line))
                  and f[3].lower() == q["owner"].lower()), None)
        out[a["id"]] = {"status": "stale" if n is None else "applied", "at": stamp, **{k: a.get(k) for k in ("key", "action", "to")}}
        if n is None: continue
        if a["action"] == "extend":
            text[n] = re.sub(r"^(\s*\|?\s*)[^|]*?(?=\s*\|)", lambda m: m.group(1) + a["to"], text[n], count=1)
        else:
            f = [c.replace("|", "/") for c in queue_cells(text.pop(n))]
            gone.append(f"{clock():%Y-%m-%d} | {f[1]} | {f[2]} | dropped by the founder from the dashboard")
    if any(r["status"] == "applied" and r.get("action") != "note" for r in out.values()):  # a note changes no file here
        if renamed: reg.write_bytes(md.encode())
        if any(r["status"] == "applied" and r.get("action") in ACTS for r in out.values()): path.write_bytes("\n".join(text).encode())
        if gone:
            old = done.read_text() if done.exists() else "# Done log\ndate | kind | item | outcome\n"
            done.write_text(old + ("" if old.endswith("\n") or not old else "\n") + "\n".join(gone) + "\n")
        if synced:
            files = [str(f.resolve()) for f in (path, done, renamed and reg) if f and f.exists()]
            n = sum(r["status"] == "applied" and r.get("action") != "note" for r in out.values())
            if git("add", "--", *files).returncode or git("commit", "-qm", f"fleet: {n} action{'s' * (n != 1)} from the dashboard", "--", *files).returncode \
                    or git("push", "-q").returncode:
                print("apply: applied and committed here, but not pushed; the next push from this checkout carries it", file=sys.stderr)
    return out

# --- weight: what every run loads, against its budget

BUDGETS = {"charter_kb": 32, "reports": 30, "index_lines": 150, "index_kb": 20, "lessons": 15}

def weight(rows):
    """Each loop's charter (read in full every run), its lessons (one `- ` line each), its report folder and each agent memory index, measured against the
    budgets in fleet.json (`budgets`, defaults BUDGETS; `memory` globs the indexes). Over budget is work for
    consolidate/CONSOLIDATE.md, which moves what is past its use into an archive the file links to and never deletes it."""
    b = {**BUDGETS, **C.get("budgets", {})}
    by = lambda key: {r[key]: [x["loop"] for x in rows if x.get(key) == r[key]] for r in rows if r.get(key)}
    items = [{"kind": "charter", "path": tilde(f), "where": where(f), "loops": ls, "size": round(len(read(f).encode()) / 1024, 1),
              "unit": "KB", "budget": b["charter_kb"]} for f, ls in by("charter_file").items() if f.suffix == ".md"]  # a script as charter is code, not context
    items += [{"kind": "lessons", "path": tilde(f), "where": where(f), "loops": ls, "size": sum(l.startswith("- ") for l in read(f).splitlines()),
               "unit": "lessons", "budget": b["lessons"]} for f, ls in by("lessons_file").items()]
    items += [{"kind": "reports", "path": tilde(d), "where": where(d), "loops": ls, "size": len(dated(d)), "unit": "files",
               "budget": b["reports"]} for d, ls in by("reports_dir").items()]
    for f in sorted({Path(p) for g in C.get("memory", []) for p in glob.glob(os.path.expanduser(g))}):
        text = f.read_text(errors="replace")
        n, kb = len(text.splitlines()), round(len(text.encode()) / 1024, 1)
        items.append({"kind": "memory", "path": tilde(f), "where": tilde(f), "loops": [], "size": n, "unit": "lines",
                      "budget": b["index_lines"], "kb": kb, "kb_budget": b["index_kb"], "over": n > b["index_lines"] or kb > b["index_kb"]})
    return sorted(({"over": i["size"] > i["budget"], **i} for i in items), key=lambda i: (not i["over"], i["kind"], i["path"]))

# --- code health

def code(rows, now):
    """The code dataset: a row a project repo with its DORA and factory numbers (each 12-week series a comma line, oldest
    first, blank where unmeasured) and a row a hotspot, from today's fleet/code_read.py reading, read once a day."""
    import code_read
    r = code_read.daily(rows, now)
    if not r: return []
    of = {x["project"]: x["scope"] for x in rows}
    spark = lambda xs: ",".join("" if x is None else str(x) for x in reversed(xs))
    out = []
    for repo, x in r["repos"].items():
        base = {"repo": repo, "project": x["project"], "scope": of.get(x["project"], "General"), "as_of": x.get("as_of", r["date"])}
        out.append({**base, "kind": "repo", "branch": x["branch"], "git": x["git"], **x["now"], **x["factory"],
                    **{f"{k}_weeks": spark(x[k]) for k in ("deploys", "direct", "lead", "failure", "restore")},
                    "undone_prs": ", ".join(f"#{u['pr']} {u['kind']}" for u in x["undone"]) or None})
        out += [{**base, "kind": "hotspot", **h} for h in x["hotspots"]]
    keys = list(dict.fromkeys(k for o in out for k in o))  # one shape for every row, as a dataset's columns
    return [{k: o.get(k) for k in keys} for o in out]

# --- output

def write(name, rows, meta):
    C["out"].mkdir(parents=True, exist_ok=True)
    (C["out"] / f"{name}.json").write_text(json.dumps({"rows": rows, "meta": meta}, indent=1, ensure_ascii=False) + "\n")

def html(rows, items, meta, title, changes=(), questions=((), ()), heard=((), ()), spent=(), code=(), store=None):
    """The same page the claude.ai dashboard runs, with a local stand-in for its runtime and the data inlined. `store`, a
    test's saved rows ({actions: {id: row}, applied: {id: row}}), turns on the stand-in's db; see dashboard/local.js."""
    data = json.dumps({"loops": {"rows": rows, "meta": meta}, "waiting": {"rows": items, "meta": meta[:1]},
                       "changes": {"rows": list(changes), "meta": meta[:1]},
                       "questions": {"rows": list(questions[0]), "meta": list(questions[1])},
                       "talk": {"rows": list(heard[0]), "meta": list(heard[1])},
                       "costs": {"rows": list(spent), "meta": meta[:1]},
                       "code": {"rows": list(code), "meta": meta[:1]},
                       "look": json.loads((ROOT / "dashboard/look.json").read_text()),
                       "params": json.loads((ROOT / "dashboard/params.json").read_text()), "running": (C["out"] / "running.js").resolve().as_uri(),
                       **({"store": store} if store else {})}, ensure_ascii=False).replace("<", "\\u003c")  # no </script> or <!-- can end the script
    page = (ROOT / "dashboard/index.html").read_text()
    shim = (ROOT / "dashboard/local.js").read_text()
    (C["out"] / "dashboard.html").write_text(
        '<!doctype html>\n<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
        f'<title>{title}</title></head><body>\n<script>window.FLEET = {data};</script>\n<script>{shim}</script>\n'
        f'<div id="dash-root">\n{page}\n</div>\n</body></html>\n')

USAGE = "usage: fleet.py [--check | --running | --apply <actions.json>]\n  (no argument) build the data files and the dashboard\n  --check        check the registry only\n  --running      rewrite only running.js, who runs now, for the local page\n  --apply FILE   apply the dashboard's actions"

if __name__ == "__main__":
    if sys.argv[1:] and sys.argv[1] not in ("--apply", "--check", "--running"):  # never build on an argument it doesn't know
        help = sys.argv[1] in ("-h", "--help")
        print(f"{__doc__}\n\n{USAGE}" if help else USAGE, file=sys.stdout if help else sys.stderr)
        sys.exit(0 if help else 2)
    if sys.argv[1:2] == ["--apply"]:  # the dashboard's actions (fleet/SYNC.md's Apply step): a JSON list in, {id: result} out
        res = apply(json.loads(Path(sys.argv[2]).read_text()))
        if res is not None: print(json.dumps(res, indent=1))
        sys.exit(res is None)
    if sys.argv[1:] == ["--check"]:  # registry only, for an outcome check: every "loop: issue" on one line, exit 1 if any;
        issues, warn = check()  # then each warning on its own line, which doesn't fail
        if issues: print("; ".join(issues))
        for w in warn: print(f"warning: {w}")
        sys.exit(bool(issues))
    if sys.argv[1:] == ["--running"]:
        live(); sys.exit(0)
    rows = build()
    counts = {}
    for r in rows: counts[r["status"]] = counts.get(r["status"], 0) + 1
    print(json.dumps(counts), "->", C["out"] / "dashboard.html")
