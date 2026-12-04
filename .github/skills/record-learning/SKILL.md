---
name: record-learning
description: Keep the repository's docs current when key information is shared or decided in a session or a pull request, such as a fact from a call, chat, email or research, a decision, an answer to an open question, or an outside system or data source behaving differently from what the docs say. Puts each fact where the next agent will read it, written the same way every time. Use it without being asked whenever one of these comes up.
---

# Record what we learned

The repository is where the project's knowledge lives. A fact that is only in a conversation, a private note or a merged pull request's description is lost to the next agent. You are done when each new fact is in its home below, in the current pull request, or in a new one if there is none.

## Where each thing goes

| What you learned | Where it goes |
| --- | --- |
| The problem, users, measures, scope or constraints | The product brief, `docs/plans/0001-product-brief.md` |
| A question nobody can answer yet, or the answer to one | The brief's open questions: add it with an owner, or remove it and put the answer where it belongs |
| A lasting choice that constrains later work | A decision record in `docs/architecture/`: a new one, or mark the old one superseded |
| A word with a particular meaning here | The glossary in `docs/architecture/` |
| Any other fact: how a data source, an outside service or today's process works | `docs/context.md` |

Start with one `docs/context.md`. Move a topic into its own file under `docs/context/` when a ticket needs that topic alone, or the file is too long to read in one go, and link it from `docs/context.md`.

## How to write it

- Edit in place. Replace what is out of date rather than adding "Update:" notes; git keeps the history.
- End each section with its source and date, for example "Source: the product owner, call, 4 Dec 2026", or a link to the page you read.
- Say each fact once. Link to it from elsewhere instead of repeating it.
- The repository may be public. Write roles, not people's names, and leave out internal system names, customers and anything the decision records keep out of the repository. What needs those stays in the team's private notes.

## Steps

1. List what was learned or decided, one line each. Skip what the docs already say.
2. Put each in its home, following the table.
3. In a pull request, list the doc changes under "Scope added". In a session, show the person the changes before writing them.
4. Say in your reply or handoff what you recorded and where.
