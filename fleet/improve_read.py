#!/usr/bin/env python3
"""The improver's reading, no model: what fleet/README.md says under "KPIs and the bar" and "Improver history", done by
arithmetic. For each loop with Improver on it appends today's kpi.jsonl line, its KPI as the dashboard reads it, and for each
change with no outcome whose PR closed, or merged and has `runs` checks since, it appends the outcome line.
Safe to run any time: a second run the same day appends nothing. Prints a summary, or with --json the same as data, with
each such loop's last 7 `1%:` lines (ideas for what to change, never evidence that a change worked)."""
import json, subprocess, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
from fleet import C, GH, ahead, checks, clock, qualities, frictions, goal, jsonl, kpi, memo_checkouts, name, num, opted_in, tables, when

FLOOR, AFTER = 1 / 3, 6  # the improver's own Floor: a hit rate of 1 in 3, once 6 changes are read
BEFORE = 7  # the checks and Goods before a change that it is read against

def history():
    """(the line each change opened with, by id; each change with its later lines merged in, later fields winning)."""
    first, merged = {}, {}
    for r in jsonl(C["improvements"]):
        if not name(r.get("id")): continue
        first.setdefault(str(r["id"]), r)
        merged[str(r["id"])] = {**merged.get(str(r["id"]), {}), **{k: v for k, v in r.items() if v is not None}}
    return first, merged

def hit_rate(merged):
    """(hits, read): of the changes read as kept or reverted, those kept with `moved` true."""
    read = [r for r in merged.values() if r.get("outcome") in ("kept", "reverted")]
    return sum(r["outcome"] == "kept" and r.get("moved") is True for r in read), len(read)

def state(c):
    """The change's PR as {state, mergedAt}, or None when gh is missing or can't read it."""
    r = GH and subprocess.run([GH, "pr", "view", c["pr"], "--json", "state,mergedAt"], capture_output=True, text=True)
    return json.loads(r.stdout) if r and r.returncode == 0 else None

def goods(rs):
    """(what is read, each valued check as (at, number)): its value, or for a running total (its lines carry `total`, so
    its values are overlapping 7-day gains) its gain per check since the loop's previous total, so a check that logged
    no total doesn't double the next gain."""
    totals = [(i, r) for i, r in enumerate(rs) if num(r.get("total"))]
    if totals: return "gains per check in total", [(b["at"], (b["total"] - a["total"]) / (j - i)) for (i, a), (j, b) in zip(totals, totals[1:])]
    return "values", [(r["at"], r["value"]) for r in rs if num(r.get("value"))]

def readable(c):
    """A change names what its read needs: its PR and loop, the failure it targets, which way its Good is better, and a
    window of 1 to 3 runs."""
    return bool(name(c.get("pr")) and name(c.get("loop")) and name(c.get("targets")) and c.get("better") in ("higher", "lower")
                and type(c.get("runs")) is int and 1 <= c["runs"] <= 3)

def unrelated(opened):
    """Whether a change's opening line, from history()'s `first`, says why it can't move its loop's Good."""
    why = opened.get("good_unrelated")
    return isinstance(why, str) and bool(why.strip())

def outcome(c, pr, rs, qs=(), apart=False):
    """The outcome line for a change whose PR closed, or merged with `runs` checks after it: kept when no failed check
    after it names its target and no Quality line in its window counts its target as a failed criterion, checks passed at
    least as often as over the BEFORE checks before its date, and neither a Good nor a Quality after it is worse than the
    worst of the BEFORE before. With `apart` (it opened as `unrelated`) a worse Good is said but reverts nothing. None
    while it can't be read yet."""
    if pr["state"] == "CLOSED": return {"id": c["id"], "outcome": "closed", "moved": False, "result": "closed without merging"}
    if pr["state"] != "MERGED": return None
    runs, merged_at, opened, target = c["runs"], when(pr["mergedAt"]), when(str(c.get("date"))), str(c["targets"])
    after = [r for r in rs if r["at"] > merged_at][:runs]
    if len(after) < runs: return None
    before = [r for r in rs if opened and r["at"] < opened][-BEFORE:]
    rate = lambda span: sum(r["check"] == "pass" for r in span) / len(span) if span else None
    worst = lambda w: (min if c["better"] == "higher" else max)(v for _, v in w) if w else None
    now, was = rate(after), rate(before)
    seen = sum(r["check"] != "pass" and target.lower() in str(r.get("detail") or "").lower() for r in after)
    end = next((r["at"] for r in rs if r["at"] > after[-1]["at"]), None)  # a run's Quality lands just after its check line
    q_after = [q for q in qs if after[0]["at"] <= q["at"] and (end is None or q["at"] < end)]  # from the first run after the merge
    seen += sum(target.lower() in [f.lower() for f in q.get("failed") or []] for q in q_after)
    q_was = min((q["quality"] for q in [q for q in qs if opened and q["at"] < opened][-BEFORE:]), default=None)
    q_now = min((q["quality"] for q in q_after), default=None)
    q_worse = None not in (q_was, q_now) and q_now < q_was
    _, good = goods(rs)
    baseline, low = worst([g for g in good if opened and g[0] < opened][-BEFORE:]), worst([g for g in good if merged_at < g[0] <= after[-1]["at"]])
    worse = None not in (baseline, low) and ahead(baseline, low, c["better"])
    kept = not seen and (was is None or now >= was) and (apart or not worse) and not q_worse
    span = f"{runs} run" + "s" * (runs > 1)
    said = [f"the failure '{target}' " + (f"came back in {seen} of {span}" if seen else f"is gone over {span}"),
            f"checks passed {now:.0%} vs " + ("no checks before" if was is None else f"{was:.0%} before")]
    if None not in (baseline, low): said.append(f"Good fell to {low:.4g}, worse than {baseline:.4g}" + ", not counted (good_unrelated)" * apart if worse else f"Good no worse than {baseline:.4g}")
    if None not in (q_was, q_now): said.append(f"Quality fell to {q_now:.4g}, worse than {q_was:.4g}" if q_worse else f"Quality no worse than {q_was:.4g}")
    return {"id": c["id"], "outcome": "kept" if kept else "reverted", "moved": kept, "pass_rate_before": was, "pass_rate_after": now,
            "baseline": baseline, "after": low, "quality_before": q_was, "quality_after": q_now, "result": "; ".join(said)}

def quality(qs):
    """A loop's Quality as the improver reads it: the latest score against its bar, and how often each counted criterion
    failed over its last BEFORE scored runs, most often first. A criterion that keeps failing is a failure to target, as a
    check's detail is: its id goes in `targets`."""
    last, fails = qs[-1], {}
    for q in qs[-BEFORE:]:
        for f in q.get("failed") or []: fails[f] = fails.get(f, 0) + 1
    return {"quality": last["quality"], "bar": last.get("bar"), "as_of": last["at"].date().isoformat(), "rubric": last.get("rubric"),
            "runs": len(qs[-BEFORE:]), "fails": dict(sorted(fails.items(), key=lambda kv: -kv[1]))}

def read():
    today, (first, merged), by, qs = clock().date().isoformat(), history(), checks(), qualities()
    done = {(r.get("date"), r.get("loop")) for r in jsonl(C["kpi"])}
    on, rubs = [r for r in tables()[0] if opted_in(r)], frictions()
    roots, loops = memo_checkouts(), [r for r in on if (today, r["Loop"]) not in done]
    kpis = [kpi(r["Loop"], by.get(r["Loop"], []), first.values(), today, True, g["floor"], g["target"]) for r in loops for g in [goal(r, roots)]]
    unread = [c for c in merged.values() if c.get("outcome") in (None, "pending")]
    outcomes, unreachable, unreadable = [], [], [c["id"] for c in unread if not readable(c)]
    for c in (c for c in unread if readable(c)):
        pr = state(c)
        o = pr and outcome(c, pr, by.get(str(c["loop"]), []), qs.get(str(c["loop"]), []), unrelated(first[str(c["id"])]))
        if not pr: unreachable.append(c["id"])
        elif o: outcomes.append(o)
    for f, new in ((C["kpi"], kpis), (C["improvements"], outcomes)):
        with open(f, "a") as out: out.writelines(json.dumps({k: v for k, v in r.items() if v is not None}) + "\n" for r in new)
    for o in outcomes: merged[o["id"]] = {**merged[o["id"]], **o}
    hits, n = hit_rate(merged)
    out = C["out"] / "loops.json"
    status = {r.get("loop"): r.get("status") for r in json.loads(out.read_text()).get("rows", [])} if out.exists() else {}
    return {"date": today, "kpi": kpis, "outcomes": outcomes,
            "reverts_owed": [c["id"] for c in merged.values() if c.get("outcome") == "reverted" and not c.get("revert_pr")],
            "open": [{k: c.get(k) for k in ("id", "loop", "change", "targets", "read_date")} for c in unread
                     if c["id"] not in unreadable and c["id"] not in {o["id"] for o in outcomes}],
            "unreadable": unreadable, "unreachable": unreachable, "frictions": {r["Loop"]: rubs.get(r["Loop"], []) for r in on},
            "quality": {r["Loop"]: quality(qs.get(r["Loop"], [])) for r in on if qs.get(r["Loop"])},
            "hit_rate": {"hits": hits, "read": n, "stopped": n >= AFTER and hits / n < FLOOR},
            "not_running": [r["Loop"] for r in on if status.get(r["Loop"]) in ("silent", "paused")]}

if __name__ == "__main__":
    r = read()
    if sys.argv[1:] == ["--json"]: print(json.dumps(r)); sys.exit()
    for k in r["kpi"]: print(f"kpi {k['loop']}: {k['kpi']}" + (f" ({k['value']} vs {k['bar']})" if "bar" in k else ""))
    for o in r["outcomes"]: print(f"change {o['id']}: {o['outcome']}, {o['result']}")
    h = r["hit_rate"]
    if r["unreadable"]: print(f"never read (a field is missing, or runs isn't 1, 2 or 3): {', '.join(r['unreadable'])}")
    if r["unreachable"]: print(f"gh couldn't read the PR, so not read today: {', '.join(r['unreachable'])}")
    print(f"open changes: {len(r['open'])} · reverts owed: {', '.join(r['reverts_owed']) or 'none'} · hit rate: {h['hits']} of {h['read']}"
          + (" · stopped: below 1 in 3" if h["stopped"] else ""))
