---
name: write-tickets
description: Turn a grilled feature plan into factory tickets, one per pull request, each holding everything an agent needs to build it; preview them all, file them for a person to triage, and check what was filed. Use after grill-plan has settled a feature.
---

# Write tickets

Each ticket is the plan for one piece of work: an agent should build it from the ticket alone. You are done when every piece of the plan is a filed sub-issue of the feature issue, in `status:triage`, the feature issue lists them, the check after filing passes, and the person has been asked to take `status:needs-grilling` off the feature issue.

## 1. Open with a header

Say what you are working on (the feature issue and its title, phase `write-tickets`), what this session may change (new sub-issues of that feature, and the ticket list on its body) and what it will not (labels other than `status:triage` on the new tickets and, on the person's yes, removing `status:needs-grilling` from the feature issue; other issues; files).

## 2. Write the tickets

1. Read the feature issue, its plan and its grilling log: scope, acceptance criteria, risks, the breakdown and its order.
2. Cut the work into tickets that each fit one pull request. A ticket that would touch unrelated areas, or needs more than a day of work, is two tickets.
3. Write each ticket with the "Agent task" sections:
   - **Problem**: what is wrong or missing, and for whom.
   - **Acceptance criteria**: one line each, every one checkable by a test, a check or a short manual step.
   - **Tests expected**, **Files in scope**, and **Feature**: the feature issue's number.
   - **Notes**: what blocks it (other tickets by number), and anything the builder needs.
   - **Suggested risk tier**, **Suggested route** and **Suggested track**, each with a one-line reason, drawn from the grilling.

## 3. Preview

Before filing anything, show every ticket in build order: its title, its label (`status:triage` only), what blocks it, and its full body as it will be filed. Where a blocker is not filed yet, call it "the ticket for <name>" in the preview. Get one yes for the whole set; a change to one ticket means showing that ticket again.

## 4. File

1. File in build order, so a blocker is filed before the tickets it blocks, and write each "Blocked by" with the real number of what is already filed. Never write a placeholder such as `#{skeleton}` or `#TBD` into a body.
2. File each as a sub-issue of the feature issue, with only the `status:triage` label. A person turns the suggestions into labels at triage.
3. On the feature issue, list the tickets in build order.

## 5. Check after filing

Read every filed body back (`gh issue view <n> --json body`) and check:

- no placeholder text: nothing matching `\{[a-z_]+\}|#TBD|#\?` (not `TODO`: a ticket may name one, as one that fills in `AGENTS.md` does)
- every `#n` it names exists, and every "Blocked by" names the right ticket
- it is a sub-issue of the feature, labelled `status:triage` only

Fix what fails, and count it in the close: a body edited after filing is what this check exists to prevent.

## 6. Close

End with a table of the filed tickets (number, title, blocked by, suggested route and risk), the bodies the check made you fix (or "none"), and what is still open.

Then ask the person to take `status:needs-grilling` off the feature issue: its plan is settled and its tickets are filed, so it should no longer show as unplanned in the Needs a person view. Remove it on their yes (`gh issue edit <feature> -R <repo> --remove-label status:needs-grilling`), or let them do it by hand. The feature issue then has no `status:` label; its tickets carry the stages.

## Writing a criterion

A criterion names an observable result: "`GET /orders` returns 404 for an unknown id", not "handles missing orders". If you cannot say how a reviewer would check it, it is not a criterion yet: take it back to grilling.
