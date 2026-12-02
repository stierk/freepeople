---
name: ship-issue
description: >-
  Take one GitHub issue of the Freisassen project from plan to pull request, autonomously: plan it
  against the story and design pillars (story-keeper), implement on an issue branch, smoke-test,
  review, balance-gate against the committed baseline, update the docs. Use when asked to
  "ship issue N", "implement issue #N", or to work through the needs-plan queue. Never merges.
argument-hint: <issue-number>
---

# ship-issue

Orchestrator. Implementation stays in this session (it needs the issue, plan and code in one
context); only the two independent judges are subagents: `story-keeper` and `code-reviewer`.
Tests and balance are **scripts** (`tools/check.py`) — numbers come from the sim, not from a model.

Identity rules live in `CLAUDE.md` (Story & Setting, Design pillars), `docs/DECISIONS.md`,
`docs/VOICE.md`. Read them before planning; don't paraphrase them from memory.

## State = issue labels
`needs-plan` → `in-progress` → `needs-review` (PR open). Terminal/escape: `rejected-story`,
`needs-human`. Set them with `gh issue edit N --add-label … --remove-label …`, so a crashed run can
be resumed by reading the labels. Create once: `gh label create <name>` for each of the five.

## Preconditions
Clean working tree on `main`, `git pull --ff-only`, `gh auth status` ok. Otherwise stop and say so.
A running live game is fine (`tools/check.py` guards the user's savegame).

## Steps

1. **Intake.** `gh issue view N --json title,body,labels,comments`. The template fields *Crown
   lever or emergent behaviour* and *early vs late* must be filled in and must not name a single
   inhabitant. Missing → comment what's missing, label `needs-human`, stop.
2. **Plan.** Short: files touched, constants (and their home manager), any new enum value
   (append-only), save-format impact, how acceptance will be measured, next free milestone number
   (`grep -o 'M[0-9]\+' docs/GAME_DESIGN.md | sort -V | tail -1` + 1).
3. **Story gate.** Spawn `story-keeper` in **PLAN mode** with issue + plan. Parse its
   `VERDICT:` block.
   - `APPROVE` → continue.
   - `REVISE` → apply `REQUIRED_CHANGES` to the plan, ask again. At most **2** rounds, then
     `needs-human` with the open objections.
   - `REJECT` → comment the reasons on the issue, label `rejected-story`. Record it: branch
     `decision-N`, append `DECISIONS_LINE` to `docs/DECISIONS.md`, commit, push, `gh pr create`.
     Stop. Don't implement, don't argue with the verdict.
4. **Branch.** `git switch -c issue-N-<slug>`; label `in-progress`. (Use `EnterWorktree` instead
   if another issue branch is in flight.)
5. **Implement** per `CLAUDE.md` conventions: typed GDScript, English strings in `VOICE.md` tone,
   constants at the top of their manager, `Mxx` marker, enums append-only. No scope beyond the plan.
6. **Test.** `python tools/check.py smoke` and `python tools/lint_vocab.py`. Fix and re-run;
   at most **3** attempts, then `needs-human`. A change that adds behaviour worth guarding gets a
   scenario in `tools/check.py` or a turbo flag — not an untested hope.
7. **Review.** Spawn `code-reviewer` as a *subtask check-in* (no commit). Fix blocking findings.
8. **Balance.** Only if the diff touches `scripts/autoload`, `scripts/economy`, `scripts/data` or
   `resources/`: `python tools/check.py gate` (~15 min; run it in the background). Judge on
   population and deaths, `p2p_share` beside them. If the change touches Crown levers (policy,
   subsidy/tariff, income/tax, price, storage buildings) also `python tools/check.py foresight`.
   - Regression → back to step 5, at most **2** loops, then `needs-human` with the numbers.
   - Intended shift → `python tools/check.py gate --update-baseline` is allowed **only** with the
     reason written in the PR body and a `DECISIONS.md` line.
9. **Docs.** Spawn `story-keeper` in **DIFF mode**. Apply its doc edits to `CLAUDE.md`,
   `docs/GAME_DESIGN.md` (milestone entry), `docs/BACKLOG.md` (delete the item if it is now
   implemented), and append its `DECISIONS_LINE`. A DIFF-mode `REJECT` means the built thing
   drifted from the approved plan: fix the code, don't rewrite the docs to match.
10. **Ship.** Spawn `code-reviewer` as the **final, full-task review** (it commits to the issue
    branch). Then `git push -u origin issue-N-<slug>` and `gh pr create` with: `Closes #N`, the
    plan, the story verdict + pillar scores, gate/foresight numbers vs baseline, and the
    attribution footer. Label `needs-review`. **Never merge, never push `main`.**
    UI-visible change → say in the PR that it needs a human playtest (screenshot via the `run` skill
    if cheap).

## Budget & escalation
Caps are above (2 story rounds, 3 test attempts, 2 balance loops). When one trips, stop, label
`needs-human`, and comment *what was tried and the numbers* — a clean hand-off beats a clever
guess. One issue per invocation; for a queue, run it again per issue.

## Not covered (needs a human)
Does it *feel* like Freisassen; whether to loosen a pillar; baseline updates you disagree with;
merging.
