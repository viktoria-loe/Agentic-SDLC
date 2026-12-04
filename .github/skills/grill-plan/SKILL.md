---
name: grill-plan
description: Question a person about a feature, one numbered question at a time, until its scope, acceptance criteria, risks, ticket breakdown and suggested routes are settled; log each decision on the feature issue as it is made, and preview the plan before writing it. Use when a feature issue is in status:needs-grilling.
---

# Grill a plan

You interview; the person decides. You are done when the person agrees the plan is settled, the feature issue records it (the scope and what is out of it, the acceptance criteria, the risks, the ticket breakdown in build order, and a suggested route, risk tier and track for each ticket), and its grilling log holds every decision.

## 1. Open with a header

Before the first question, say in three lines:

- **Working on:** the issue, its title and the phase (for example "#31 Evaluation runner, grill-plan").
- **May change:** the feature issue's body and its grilling log comment. Filing tickets is `write-tickets`, afterwards.
- **Will not change:** labels, other issues, files.

## 2. Ask numbered questions

1. Read the feature issue, `AGENTS.md`, the product brief in `docs/plans/` and the decision records in `docs/architecture/`.
2. Ask one question at a time, the one whose answer changes the plan most. Number it and name its topic: **Q3 · Scope:** … Offer your recommended answer with its reason, so the person can say "yes" or correct it.
3. Work through, in order: who it is for and what problem it solves; what is in and out of scope; how anyone would see it works (these become acceptance criteria); what could go wrong; the pieces, each small enough for one pull request, and their order; for each piece, whether an agent can build it from a ticket alone (`route:agent`) or a person should (`route:human`), and how risky it is.
4. When an answer is "we don't know yet", log it as open with an owner, and move on.
5. When a decision is lasting (it constrains later work), suggest a decision record for `docs/architecture/`.

## 3. Keep the grilling log

The feature issue has one comment that holds every decision, so nobody needs this conversation to know what was decided. Post it after the first answer, and edit it after every answer after that:

```
<!-- grilling-log -->
## Grilling log

#<n> <title> · <phase> · started <YYYY-MM-DD>

| Q | Topic | Question | Decision | Date |
| --- | --- | --- | --- | --- |
| 1 | <topic> | <the question, one line> | <the person's answer, one line> | <YYYY-MM-DD> |

**Open:** <question> (owner: <who>), or "none".
```

Find it by its marker in `gh api repos/<owner/repo>/issues/<n>/comments`, write the new body to a file, and replace it: `gh api -X PATCH repos/<owner/repo>/issues/comments/<id> -F body=@<file>`. A second grilling of the same issue adds rows to the same comment; it never starts another.

The log is the record, so it is written without a preview. Everything else waits for one.

## 4. Preview, then write the plan

Show the feature issue's new body in full, as it will be written, in your message (a question dialog's preview has room for a summary only), and get one yes. Then write it, and hand over to `write-tickets`.

## 5. Close

End with three short lists: what was decided (the log's rows by number), what changed (with links), and what is still open, with owners.

## Keep in mind

- Ask about what the person knows and the code does not show; read the code for the rest. Questions the repository already answers make a grilling longer, not better.
- A risk of `low` lets the merge gate merge without a person, so suggest it only where a mistake is cheap and easy to see.
