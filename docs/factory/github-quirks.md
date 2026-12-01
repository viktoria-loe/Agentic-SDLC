# GitHub quirks the factory works around

Every step or workflow that exists only because GitHub or Copilot behaves in a surprising way is listed here, with the evidence that it is needed. A workaround without evidence goes, or gets a test. Workflow comments point here by section.

Checked on 1 December 2026 against Agentic-SDLC (AS) and ai-bids-agentic-sdlc (AB), from the Actions API, pull request timelines and GitHub Docs. **Strong** means the docs say so or it happened several times here; **medium** means once, or the docs only suggest it.

## Scheduled runs mostly never happen

**Workaround:** `merge-gate-wake.yml` starts the merge gate when a hold ends; the gate listens to `workflow_run`; `copilot-watch.yml` exists partly because of this. Promote to stable starts every repository's skills sync instead of waiting for its hourly schedule. The schedules stay as a harmless backstop, not a safety net.

**Evidence (strong):** from 26 November to 1 December, AS's `*/15` merge gate ran 14 times out of about 487 (3%), with a median gap of 7.8 hours and a longest of 14.7; mark-ready and the skills sync were the same. AB's ran once in 24 hours. The runs are missing, not late. All 9 merges by the factory App came from dispatched gate runs, 7 of them started by the wake ([AB #4's wake](https://github.com/viktoria-loe/ai-bids-agentic-sdlc/actions/runs/46417919390)). GitHub's [schedule docs](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#schedule) say scheduled runs can be delayed and, under load, dropped.

**Open:** the weekly setup check and digest rely on one weekly cron each. Check on 8 December whether their 7 December runs exist; if not, start them some other way.

## Copilot's own runs wait for approval

**Workaround:** `mark-ready.yml` re-runs the held checks with the factory App (only when nothing under `.github/` changed), and is started by `copilot-watch.yml`, not by Copilot's run finishing.

**Evidence (strong):** GitHub [holds workflows on Copilot's pushes](https://docs.github.com/en/copilot/how-tos/use-copilot-agents/coding-agent/review-copilot-prs) until a person approves them. The approve API only takes public-fork runs: it returned 403 on [PR #21](https://github.com/viktoria-loe/Agentic-SDLC/pull/21). Every Copilot push's first attempt was `action_required` and the App's re-run passed. mark-ready's `workflow_run` trigger on "Copilot cloud agent" was held 4 times out of 4 ([example](https://github.com/viktoria-loe/Agentic-SDLC/actions/runs/46028758666)) and never ran, so it was removed. The watcher worked 2 of 2 times, 30 to 40 seconds after Copilot finished.

A re-run replays the original event, so a draft-time run replays as `skipped` and would stand as a pass ([PR #22](https://github.com/viktoria-loe/Agentic-SDLC/pull/22)): mark-ready skips any run with a real result on the same commit.

**Not a swap:** since March 2026 an admin can [turn the approval off](https://github.blog/changelog/2026-03-13-optionally-skip-approval-for-copilot-coding-agent-actions-workflows/), but for every Copilot change, including ones to `.github/workflows/`, which would then run with the secrets. The re-run's `.github/` guard is safer.

## Copilot leaves its pull request as a draft

**Workaround:** `mark-ready.yml` marks it ready when the `copilot_work_finished` timeline event appears.

**Evidence:** 5 of 5 Copilot pull requests stayed draft until someone else marked them ready; #16 sat two days (strong). The event is not documented anywhere, but it appeared on all 5 (strong that it works, none that it is supported). The documented signal, Copilot requesting a review, never appeared here.

**Open:** if GitHub renames the event, mark-ready stops silently. A Copilot draft older than a few hours with no `copilot_work_*` event should be flagged.

## Events from the workflow token start no workflows

**Workaround:** pull requests are marked ready, approved and merged with the factory App's token, never `GITHUB_TOKEN`.

**Evidence (strong):** [the docs](https://docs.github.com/en/actions/concepts/security/github_token) say `GITHUB_TOKEN` events start no runs, except dispatches, and pull request opened, synchronize or reopened, whose runs then wait for approval. The App's `ready_for_review` started pr-shape and review ([run](https://github.com/viktoria-loe/Agentic-SDLC/actions/runs/46028866285)). Marking ready needs `contents: write` as well as pull requests ([failed run](https://github.com/viktoria-loe/Agentic-SDLC/actions/runs/45795222788), fixed in #20), and so does resolving a review thread ([PR #33](https://github.com/viktoria-loe/Agentic-SDLC/pull/33)).

## CodeQL finishes last and starts nothing

**Workaround:** a gate run that finds only checks still running wakes the gate again five minutes later.

**Evidence (strong):** 4 of 4 times, the five-minute wake was the run that started the hold, after CodeQL's analysis finished last ([example](https://github.com/viktoria-loe/Agentic-SDLC/actions/runs/46398267913)).

**Being tested:** CodeQL's default setup is a workflow named `CodeQL`, and the gate now also listens to it. If the next factory pull request shows a gate run seconds after CodeQL finishes, the wake is needed only for Copilot's pull requests, whose `workflow_run` events are held.

## Workflows from a repository's first push may be unregistered

**Workaround:** after the first push, check `gh workflow list`; if a workflow file is missing from it, push a commit that changes that file (a trailing blank line). `Register-Workflows` in the setup scripts does this, and the setup check reports it.

**Evidence (medium):** on AB, the dispatch-only and scheduled workflows stayed unregistered after the first push, through a later push and a branch, until [PR #2](https://github.com/viktoria-loe/ai-bids-agentic-sdlc/pull/2) changed them; `gh workflow run skills-sync.yml` returned 404 before it. agentic-skills' first push registered all of its workflows, so it does not always happen, and no doc mentions it.

## A pull request's author cannot approve it

**Workaround:** the skills sync opens its pull request with `COPILOT_ASSIGN_TOKEN`, a person's token, not with the factory App, because the factory App approves and merges it. The App only reads the factory repository's skills.

**Evidence (strong):** GitHub [does not let a pull request's author approve it](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/reviewing-changes-in-pull-requests/approving-a-pull-request-with-required-reviews). Opening the sync with the App would start its checks (App events do start workflows), but the merge gate's approval would then fail. Not tried here.

## Copilot needs a person's token

**Workaround:** `COPILOT_ASSIGN_TOKEN`, a fine-grained personal token (a service account's, in an organisation), assigns Copilot and posts the `@copilot` request for fixes.

**Evidence:** [assigning Copilot through the API needs a user token](https://docs.github.com/en/copilot/how-tos/use-copilot-agents/cloud-agent/use-cloud-agent-via-the-api) (strong). Copilot [answers comments only from people with write access](https://docs.github.com/en/copilot/how-tos/use-copilot-agents/cloud-agent/make-changes-to-an-existing-pr); a comment from an App was never tried (medium).

## Copilot CLI reads skills from the working directory

**Workaround:** before the review, `review.yml` replaces the pull request's `.github/skills/`, `.github/instructions/`, `AGENTS.md` and `CLAUDE.md` with master's.

**Evidence (medium):** seen on #28 and #29 on 27 November, when a pull request's own skills reviewed it. It is also a security boundary, so it stays whatever the evidence.

## Kept without evidence, because they cost one call

- `dispatcher.yml` checks that Copilot really was assigned, because the assignees API is said to ignore assignees it cannot add silently. Never seen here.
