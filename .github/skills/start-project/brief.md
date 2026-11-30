# Brief

The product brief sets direction for everything after it: every decision record, feature and ticket traces back to it. It makes no tickets.

## Grill it

Start from the scoping notes. Grill in this order, because each answer narrows the next: the problem and who has it; the first users and the task each does today; what "working" means, as measures with today's numbers; what the first version does and does not do; the constraints. Test each answer against the notes: a scope that serves no user in them, or a measure nobody can count today, goes back to the person. Carry every open question from the notes into the brief with its owner, or settle it now.

## Write it

Save it as `docs/plans/0001-product-brief.md`:

```markdown
# <Product name>: product brief

<One paragraph: the product, who it is for, and the change it makes for them.>

## Problem
<What goes wrong today, for whom, and what it costs, with the numbers from the call.>

## Users
| Role | How many | The task they do today | What changes for them |
| --- | --- | --- | --- |

## What working means
| Measure | Today | Target for the first version | How we count it |
| --- | --- | --- | --- |

## Scope
**The first version does:** <a short list, each item a thing a user can do>
**It does not:** <a short list, each with the reason>
**It never:** <the hard limits: data it must not send, actions it must not take>

## Constraints
<Data and where it may go; where the product runs; the tools it must fit with; budget and dates.>

## Open questions
| Question | Owner | Needed by |
| --- | --- | --- |

## Sources
<The scoping notes, and anything else the brief rests on, as links.>
```

## Done

The phase is done when the brief is merged on `master` by pull request and the person agrees it says what they mean. A constraint the product must meet ("it runs in our Azure tenant") belongs in the brief; a choice between ways to meet it (a framework, a database, a design) waits for the Decisions phase.
