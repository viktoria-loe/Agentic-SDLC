---
name: triage
description: Walk a person through the factory's triage queue one ticket at a time, recommend each ticket's route, risk and track with reasons, set labels only on the person's yes, and leave a triage record on each issue. Use when a person wants to triage, or asks what is waiting in status:triage or status:waiting.
---

# Triage

The person decides; you prepare each decision so it takes a minute. You are done when every ticket the person went through has its labels and one triage record, and the person has the closing table.

## 1. Open the session

Say which repository you are triaging and how many tickets wait. Read the queue, and the tickets already triaged that wait on a blocker:

```
gh issue list -R <owner/repo> --label status:triage --state open --json number,title,labels,body,createdAt --limit 100
gh issue list -R <owner/repo> --label status:waiting --state open --json number,title,labels,body,createdAt --limit 100
```

Leave out `type:feature` issues, which are grilled, not triaged, and the weekly digest (title "Factory digest: …"), which is read in the gardening review. Read each ticket's blockers from the "Blocked by #n" lines in its Notes, and check whether each blocker is still open. Then show the queue as a table, in this order:

1. **Unblocked:** `status:waiting`, and every blocker is now closed. These were triaged already; each needs only the person's yes to move on (step 2, "Unblocked").
2. **Can start:** `status:triage`, no open blocker.
3. **Blocked, not yet triaged:** `status:triage`, a blocker still open.

Below the table, list the `status:waiting` tickets that still wait, and on what. They need nothing this session.

A `status:triage` ticket that already has a triage record saying "waiting on #n" was triaged before `status:waiting` existed. Treat it as triaged: recommend `status:waiting` if a blocker is still open, or treat it as Unblocked if none is.

Within each group, follow the build order listed on the ticket's feature issue, then oldest first. Ask the person to start at the top, or to pick a ticket.

## 2. One card per ticket

Read the ticket and its feature issue. Show one card:

- **#n Title** (feature #m)
- **Problem:** one line.
- **Suggested:** the route, risk and track from the ticket, each with its reason.
- **Checks**, each one OK or a problem in a few words:
  - every acceptance criterion is checkable by a test, a check or a short manual step
  - files in scope are named
  - it fits one pull request: one area, under a day of work
  - blockers, each open or closed
  - factory files in scope (`.github/`, `.claude/`, `AGENTS.md`, `CLAUDE.md`): then it is `route:human`, and a person merges it
- **Recommendation:** the labels to set, and whether it becomes ready now or waits. Say why where you differ from the ticket's suggestion.

Then ask: **yes**, **change** (say what), **skip**, **grill**, or **stop**.

Where the remaining tickets are alike (all waiting on a blocker, say), you may show up to four cards at once, as separate questions. Each card still gets its own answer.

**Unblocked.** A `status:waiting` ticket was checked when it was triaged, so its card is short: the labels it has, its triage record's date, each blocker and that it is closed, and the recommendation: `status:ready`, or `status:in-progress` if an open pull request already closes it. Ask: **yes**, **re-triage** (show the full card above, if the ticket or its blockers changed what it needs), **skip**, or **stop**. The person may also move it by hand; then there is nothing for you to do but update the record.

How to recommend:

- `route:agent` only when an agent can build it from the ticket alone: its tests run in CI, and it needs no private data, account or decision from outside the repository. Otherwise `route:human`.
- `risk:low` only where a mistake is cheap and easy to see: it lets the merge gate merge without a person.
- A failed check means **grill**, unless the fix is small and the person agrees to it now (a missing file in scope, a criterion reworded to be checkable). Make that edit to the ticket body before setting labels, and name it in the triage record.
- `status:ready` only when no blocker is open. A ticket with an open blocker gets its route, risk and track labels and `status:waiting`, with "waiting on #n" in its record. When its blockers close, the factory comments on it, and the next triage session lists it as Unblocked.
- Work already started: if an open pull request closes the ticket (`gh pr list -R <repo> --search "<n> in:body" --state open`), recommend `status:in-progress` in place of `status:ready`, and name the pull request on the card.
- Warn on the card when the answer will start Copilot: the dispatcher assigns it as soon as a ticket has both `status:ready` and `route:agent`.

## 3. Apply the person's answer

Only after a yes for this ticket. A yes for one ticket is not a yes for the next. The person may say "yes to the rest as recommended": then show every change for the remaining tickets as one list, and apply them after one more yes.

| Answer | Labels |
| --- | --- |
| Yes, ready | `gh issue edit <n> -R <repo> --add-label "route:<x>,risk:<y>,track:<z>,status:ready" --remove-label status:triage` |
| Yes, already started | as "Yes, ready", with `status:in-progress` in place of `status:ready` |
| Yes, waiting | `gh issue edit <n> -R <repo> --add-label "route:<x>,risk:<y>,track:<z>,status:waiting" --remove-label status:triage` |
| Yes, unblocked | `gh issue edit <n> -R <repo> --add-label status:ready --remove-label status:waiting` (or `status:in-progress`, as above) |
| Grill | `gh issue edit <n> -R <repo> --add-label status:needs-grilling --remove-label status:triage` |
| Skip, stop | no change |

The factory's approval hook asks the person again before any gate label (`status:ready`, `route:*`, `risk:*`) is set. That is expected: say so once, at the first ticket.

Then post one **triage record** on the issue. It starts with the marker, so the next session can find it:

```
<!-- triage-record -->
**Triaged** <YYYY-MM-DD>: `route:<x>`, `risk:<y>`, `track:<z>`; ready | in progress in #<pr> | waiting on #<n> | sent to grilling.
Why: <one line, the person's reason where they gave one>.
Changed in the ticket: <the small fix, or "nothing">.
```

A ticket has one triage record. If it already has one (an unblocked ticket made ready, or a change of mind), edit that comment instead of adding another: find its id with `gh api repos/<owner/repo>/issues/<n>/comments` and `PATCH` it.

## 4. Close the session

Show a table of every ticket you went through:

| Ticket | Labels set | Now | Note |
| --- | --- | --- | --- |

Below it, list what is still in `status:triage`, and each `status:waiting` ticket with what it waits on. Nothing else changes after this table.
