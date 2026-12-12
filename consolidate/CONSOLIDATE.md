# Consolidate: keep what every run reads small, and lose nothing

Loops write every day, and some of what they write is read again on every run: a loop's charter, an agent's memory index. Left alone those only grow. Runs get slower and dearer, and a memory index past the length its tool loads is cut off without a word. Consolidation moves what is past its daily use into an archive file the original links to. It never deletes. A decision or an event that mattered is either still where the run reads it, or one link away.

Size and meaning aren't loops of their own; the [fold pass](#fold-pass) is. `fleet/fleet.py` measures each file against its budget, with no model, and writes `<out>/weight.json`. Whatever loop does your spare work (a chief of staff or queue loop) gets the files that are over, and follows this page for each one, one PR or one folder at a time. Or run it by hand.

## Budgets

Set in `fleet.json` under `budgets`; these are the defaults.

| What | Budget | Why |
|---|---|---|
| A loop's charter (`charter_kb`) | 32 KB | read in full on every run of the loop |
| A loop's lessons (`lessons`) | 15 lines | read on every run; the loop merges its own, so one over budget is the chief's call on what goes |
| A report folder (`reports`) | 30 dated files | runs read the latest few, people browse the rest |
| An agent memory index (`index_lines`, `index_kb`) | 150 lines, 20 KB | Claude Code loads the first 200 lines or 25 KB of `MEMORY.md` and drops the rest |

`memory` in `fleet.json` is a list of globs for the indexes to measure, such as `~/.claude/projects/*/memory/MEMORY.md`.

## What moves and what stays

Stays where the run reads it:
- every `mission` block, byte for byte, and with it the Floor and Source (only their owner changes those);
- every rule, hard limit and step the loop still follows, and every decision still in force, with its date (its full reasoning may move);
- anything a script parses: the `status:` line, the report section and its `YYYY-MM-DD.md` path, the Orders link, any format a check reads.

Moves to the archive, word for word:
- history: what happened when, incidents and their timelines, old numbers;
- experiments that have concluded (the rule they left behind stays);
- rules that were replaced, with the date and what replaced them;
- in a memory index, entries about work that is finished or a project that is gone, and duplicates (keep the better one).

The check proves nothing was lost, not that what moved was past its use, so whoever grades the PR reads every moved line. If you can't tell whether something is still in use, it stays. Under budget is the aim, not a reason to move a live rule; a file that can't get under budget safely is reported with why.

## How, by kind

**Charter.** The archive is `<NAME>.archive.md` beside it (`docs/OPS_LOOP.archive.md` for `docs/OPS_LOOP.md`), newest on top, each move under a heading `## Moved YYYY-MM-DD from "<section>"`. The charter keeps one line where the moved text was, or one near the top, linking the archive. One PR per charter, in its repo, graded like any other. Don't consolidate a charter while an improver change on it is still being read; it would muddy the read.

**Lessons.** The loop merges and folds its own lessons; it reached you because it couldn't, or asked. Pick the line with the weakest or oldest evidence, ask its loop's parent if two are close, and move it word for word to `<name>.archive.md` beside the file, under `## Moved YYYY-MM-DD`, and add one line under the header linking that archive (`Moved lessons: [<name>.archive.md](<name>.archive.md)`, not a `- ` line, which would count as a lesson). Never rewrite a lesson here. One PR per file, graded like any other, with `check.py`'s proof in it.

**Report folder.** `git mv` the dated reports older than the newest 30 into `<folder>/archive/`, in a PR whose diff is renames only. Nothing else changes.

**Memory index.** Memory folders aren't in git, so nothing in them is ever deleted. Only the index shrinks, and its lines move word for word; the memory files stay where they are, so every link still works. First choice: group a narrow topic (one side project, one hobby, personal details for forms) into `topic-<name>.md` in the same folder, and leave one index line for it that says when to read it: `- [Garden app](topic-garden.md): 21 memories about the side project; read before working on it`. Those memories are still live, one link away. Only what is over, a finished project or a closed watch, goes to `archive.md`, under a heading with the date, linked by the index's last line: `- [Archive](archive.md): older memories, out of the index; read it when a past decision or event matters`. To merge two duplicate memories, write the merged text into one, then move the other's index line to the archive; both files stay.

## Meaning pass

Size is one trigger. The other is meaning: a memory that is stale, too broad, never used or a duplicate survives as long as the index stays small, and an agent misled by it acts on a fact that is no longer true. So once a week one memory folder gets read for meaning, with the same rule: move, never delete.

`consolidate/meaning.py` picks it, with no model: among the folders of the indexes `memory` globs, those with at least `meaning.min` memory files (default 10; most `*/memory` folders are empty scratch), the one reviewed longest ago, and none while another pass was done, or a `meaning` line was closed some other way, in the last `meaning.days` (default 7), so a line dropped over a queue cap comes back the next week, not the next day. `meaning.skip` in `fleet.json` lists folders it leaves out. A pass counts as done from its done-log line (kind `meaning`, the item the folder's path, the outcome starting "done"), and `--record` keeps that date in `meaning.state` (default `meaning.json` in home). Run it without flags for a dry run: it prints the folders and the one due. A heartbeat hook runs it with `--record` and files the due folder as one queue line of kind `meaning`, not `consolidate`, so it never hides a size line.

The pass, for that one folder:
1. Copy the folder as it is to `<folder>/.before/YYYY-MM-DD/`. Memory folders aren't in git, so this copy is the diff's other side; only `MEMORY.md` loads, so it costs no context.
2. Read every memory, then check each claim that could have changed against its source: the queue, the done log, the repo, the file it names. Look for:
   - **stale**: its date has passed, its work is finished, or a fact is now wrong. A dated plan that ran becomes the outcome, with an absolute date.
   - **duplicated**: two memories that say the same, or one that an instruction file loaded every session (`~/.claude/CLAUDE.md` and what it includes) already says. A memory that adds anything the other lacks, even one how-to line, isn't a duplicate: its index line stays.
   - **easy to re-derive**: what the repo, its docs or `git log` already hold, with nothing a person said or decided on top.
   - **too broad**: one memory covering several unrelated rules, so its index line can't say when to read it.
   - **a pile of patches**: several memories that each record one incident's fix for the same root cause. Merge them into one memory that states the principle, as for duplicates.
   Durable rules and the reasons for them stay. If you can't tell whether a memory is still in use, it stays.
3. Act, moving and never deleting. When `archive.md` is new, the index's last line links it: `- [Archive](archive.md): older memories, out of the index; read it when a past decision or event matters`.
   - a duplicate or a re-derivable memory: its index line moves word for word to `archive.md`, under `## Moved YYYY-MM-DD, meaning pass` and a line saying why. Merging two: write what one lacks into the other first. Both files stay.
   - a stale fact: write the new fact in the memory, move the old lines word for word to `archive.md` under a line naming the file, and add `Corrected YYYY-MM-DD; the old text is in [archive.md](archive.md).` to the memory. If its index line changes, the old one moves the same way.
   - too broad: split it into memories that each hold one rule, and move the broad one's index line.
4. Prove it: `check.py` on the index and on every memory a line moved out of, each against its copy in `.before/` with `archive.md` as the archive (each of them links it), and on `archive.md` against its old copy when it existed. A memory that only gained text, such as the one a duplicate merged into, loses nothing and needs no check; the reviewer reads what it gained.
5. Have a subagent with fresh context grade it. Give it only this section, the `.before/` path and the folder, nothing of your reasons; it reads every moved or changed line, checks each claim against its source, names any memory that should have changed and didn't, and returns a verdict and findings. An agent can't judge its own memory alone. Fix or answer each finding, then run step 4 again.
6. Close the queue line with one done-log line: `YYYY-MM-DD | meaning | <folder> | done: <before-copy path>; <each check.py line>; reviewer <verdict>, <findings and what each became>`. With no diff to review, that line is what gets read. A folder whose project is gone gets no moves: its line says `done: orphan, nothing moved`, with why, and asks for the folder in `meaning.skip`.

## Fold pass

Moving keeps a file small only while it holds history. Once every line is a live rule, nothing is left to move, yet the file keeps growing, because each surprise leaves a patch: "after the 3 Dec outage, retry the build once", then the deploy, then the upload. A pile of patches misses the root cause, and nobody can test those constraints together. The fold pass replaces several patches with the one principle they were patching. It prefers one principle over trimmed words.

It is a weekly loop of its own (`consolidate/fold.sh`, scheduled like any loop, its check running `fold.py check`), because it rewrites live rules, which the size and meaning steps never do. `fold.py` picks one file a run from `fold.files` in `fleet.json`: the one grown most since its last fold. The runner gives you a worktree of its repo on a fresh branch, the file as it was, and the path for the run's report.

The pass, for that one file:
1. Read the whole file. Find the groups: rules that say the same thing (duplicates), rules a later rule replaced, rules that no longer match the code or the files they name (check them), and patches written after one incident that are a case of a more general rule.
2. For each group, write the one principle in the file, where the rules it replaces stood: general enough that each old patch follows from it, and dated `(folded YYYY-MM-DD)`. A patch that adds something the principle can't give stays.
3. Move every replaced line, word for word, to `<NAME>.archive.md` beside the file, newest on top, under `## Folded YYYY-MM-DD into "<principle, short>"` and one line saying why. The file links its archive once. Nothing is deleted, so `check.py` still proves nothing was lost.
4. Leave alone: every `mission` block, the X-class rules of your merge policy and anything else only the founder decides, settings files that are the founder's alone (such as `experiments.json`), table rows (scripts parse them), and dated rules whose read date hasn't come. Don't fold a file while an improver change on it is still being read.
5. Have a subagent with fresh context grade it. Give it only this section, the file as it was, the file now and the archive, nothing of your reasons. It asks what a loop reading only the new file would now do differently, and whether each principle really covers the patches under it. It returns a grade (A: fold as is; B: fix, with findings) and findings. Fix each finding and grade again until A, or undo the fold that can't reach it.
6. Write the report: the file, then for each fold the principle, the patches it replaced and why, then the line `Reviewer: <grade>, <findings and what each became>`. When nothing should fold, leave the file unchanged and write `Nothing folded:` with why. Never cut words to pass the check.

The check fails if the report is missing or doesn't name the file, `check.py` finds a lost line, the archive has no `## Folded` heading for today, a table line changed, the file didn't get smaller, or the report has no `Reviewer:` line. It reads the file as it was from git, so the run can't touch what it's judged against. It prints the sizes before and after, so the run needn't measure them. A passing fold becomes a PR, merged by the runner when the reviewer graded A, or by the repo's own PR sweep for a file whose `merge` is false.

## Proof, before you open the PR or call it done

Save each file as it was before you touch it, then run, for every changed file:

```bash
python3 <factory>/consolidate/check.py <before> <after> <archive>
```

It passes only when every line of the old file is still in the new one or in the archive, the `mission` blocks are unchanged, and the new file links the archive. Run it on the archive too, against its old copy, when it already existed: an archive only grows. Put its output line in the PR body or the run's report. A report folder's proof is its diff: renames only.
