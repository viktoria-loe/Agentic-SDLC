---
name: triage
description: Walk a person through the factory's triage queue one ticket at a time, recommend each ticket's route, risk and track with reasons, set labels only on the person's yes, and leave a triage record on each issue. Use when a person wants to triage, or asks what is waiting in status:triage.
---

# Triage

The person decides; you prepare each decision so it takes a minute. You are done when every ticket the person went through has its labels and one triage record, and the person has the closing table.

## 1. Open the session

Say which repository you are triaging and how many tickets wait. Read the queue:

```
gh issue list -R <owner/repo> --label status:triage --state open --json number,title,labels,body,createdAt --limit 100
```

Leave out `type:feature` issues, which are grilled, not triaged, and the weekly digest (title "Factory digest: …"), which is read in the gardening review. Read each ticket's blockers from the "Blocked by #n" lines in its Notes, and check whether each blocker is still open. Then show the queue as a table, in this order:

1. **Can start:** no open blocker.
2. **Waiting:** already triaged (it has a triage record, step 3) but a blocker is still open. Show what each one waits on.
3. **Blocked, not yet triaged:** the rest.

Within each group, follow the build order listed on the ticket's feature issue, then oldest first. Ask the person to start at the top, or to pick a ticket.

## 2. One card per ticket

Read the ticket and its feature issue. Show one card:

- **#n Title** (feature #m)
- **Problem:** one line.
- **Suggested:** the route, risk and track from the ticket, each with its reason.
- **Checks**, each one OK or a problem in a few words:
  - every acceptance criterion is checkable by a test, a check or a short manual step
  - a result to show is named, from synthetic or fixture data, or "None" where there is nothing to run
  - files in scope are named
  - it fits one pull request: one area, under a day of work
  - blockers, each open or closed
  - factory files in scope (`.github/`, `.claude/`, `AGENTS.md`, `CLAUDE.md`): then it is `route:human`, and a person merges it
- **Recommendation:** the labels to set, and whether it becomes ready now or waits. Say why where you differ from the ticket's suggestion.

Then ask: **yes**, **change** (say what), **skip**, **grill**, or **stop**.

Where the remaining tickets are alike (all waiting on a blocker, say), you may show up to four cards at once, as separate questions. Each card still gets its own answer.

How to recommend:

- `route:agent` only when an agent can build it from the ticket alone: its tests run in CI, and it needs no private data, account or decision from outside the repository. Otherwise `route:human`.
- `risk:low` only where a mistake is cheap and easy to see: it lets the merge gate merge without a person.
- A failed check means **grill**, unless the fix is small and the person agrees to it now (a missing file in scope, a criterion reworded to be checkable). Make that edit to the ticket body before setting labels, and name it in the triage record.
- `status:ready` only when no blocker is open. A ticket with an open blocker gets its route, risk and track labels and stays in `status:triage`, with "waiting on #n" in its record.
- Work already started: if an open pull request closes the ticket (`gh pr list -R <repo> --search "<n> in:body" --state open`), recommend `status:in-progress` in place of `status:ready`, and name the pull request on the card.
- Warn on the card when the answer will start Copilot: the dispatcher assigns it as soon as a ticket has both `status:ready` and `route:agent`.

## 3. Apply the person's answer

Only after a yes for this ticket. A yes for one ticket is not a yes for the next. The person may say "yes to the rest as recommended": then show every change for the remaining tickets as one list, and apply them after one more yes.

| Answer | Labels |
| --- | --- |
| Yes, ready | `gh issue edit <n> -R <repo> --add-label "route:<x>,risk:<y>,track:<z>,status:ready" --remove-label status:triage` |
| Yes, already started | as "Yes, ready", with `status:in-progress` in place of `status:ready` |
| Yes, waiting | `gh issue edit <n> -R <repo> --add-label "route:<x>,risk:<y>,track:<z>"` (stays in `status:triage`) |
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

A ticket has one triage record. If it already has one (a waiting ticket made ready later, or a change of mind), edit that comment instead of adding another: find its id with `gh api repos/<owner/repo>/issues/<n>/comments` and `PATCH` it.

## 4. Close the session

Show a table of every ticket you went through:

| Ticket | Labels set | Now | Note |
| --- | --- | --- | --- |

Below it, list what is still in triage and what each waiting ticket waits on. Nothing else changes after this table.
