---
name: start-project
description: Take a new factory repository from a name to work agents can build, one phase per run, with a person - the scoping call, the product brief, the architecture decisions, the required test check, the walking skeleton and the first features. Use when a factory repository has no product brief in docs/plans/, or has not yet reached a green walking skeleton.
---

# Start a project

The factory runs on an empty repository, but agents build well only once the repository says what the product is and what "working" means. You work with a person (this is `route:human` work), one phase per run. You are done with the project's start when a walking skeleton is merged with its test check required, and the first features wait in `status:needs-grilling`.

## 1. Find the phase

Check the repository in this order and run the first phase whose sign is missing. Tell the person which phase it is and why, and stop after that phase.

| Phase | Its sign that it is done | Detail |
| --- | --- | --- |
| Scoping call | The person has notes from a scoping call: answers to the questions in `scoping-call.md`, with owners for what is still open | [scoping-call.md](scoping-call.md) |
| Brief | `docs/plans/0001-product-brief.md` is on `master` | [brief.md](brief.md) |
| Decisions | `docs/architecture/` holds a decision record for the stack, and one for each topic in `decisions.md`, or a `type:spike` ticket for it | [decisions.md](decisions.md) |
| Working | "How to verify work" in `AGENTS.md` has real commands, `copilot-setup-steps.yml` exists, and the test job is a required check on `master` | [working.md](working.md) |
| Walking skeleton | `master` builds, runs and passes at least one test, with the required test check green | [skeleton.md](skeleton.md) |
| Backlog | Each feature anyone can name is an issue labelled `type:feature` and `status:needs-grilling` | [skeleton.md](skeleton.md#backlog) |

Read the phase's file before you start it. Each one ends on what the phase leaves behind.

## 2. How to grill

Every phase except Working is a grilling, run the way [`grill-plan`](../grill-plan/SKILL.md) runs one:

- **Header:** open by saying the phase, the issue it works on, and what this run may change (a file, issue bodies, new issues).
- **Numbered questions:** one at a time, the one whose answer changes the outcome most, numbered with its topic, with your recommended answer and its reason, so the person can say "yes" or correct it. Ask about what the person knows; read the repository, the brief and the decision records for the rest. When an answer is "we don't know yet", record it as open with an owner, and move on.
- **Grilling log:** one `<!-- grilling-log -->` comment on the phase's issue, edited after every answer. A phase with no issue keeps it as the same comment on its pull request, not in the description, which the pull request's own evidence is written into.
- **Preview:** show every file, issue and label about to be written, and get one yes before writing any of it. File issues the way [`write-tickets`](../write-tickets/SKILL.md) does, including its check after filing.
- **Close:** what was decided, what changed (with links), and what is still open, with owners.

## 3. Land it

Each phase ends in one pull request (or, for the skeleton and backlog, issues). `AGENTS.md`, `.github/` and `docs/architecture/` need a person to merge, so say so in the pull request and leave the merge to them. Record each lasting choice where the next agent will read it: the brief, a decision record, or `AGENTS.md`. A choice that lives only in this conversation is lost.

After the Backlog phase, hand over to `grill-plan` for the first feature.
