# Walking skeleton and backlog

## Walking skeleton

A walking skeleton is the thinnest version of the product that runs end to end: it builds, starts, does one trivial thing a user could see, and passes one test through the required `test` check. It proves the stack, the structure record and the checks together before any feature leans on them.

1. Grill it lightly: the one trivial thing it does, and the layers it passes through (per the structure record). Keep it to two or three tickets.
2. File a feature issue for it, then its tickets with `write-tickets`. Suggest `route:human` and `risk:medium` for each: it sets the patterns every later ticket copies, so a person builds it and a person merges it.
3. The person works the tickets with `work-ticket`.

The skeleton is done when its tickets are merged, `master` builds and runs, and the `test` check is green on `master`.

## Backlog

Ask the person for every feature anyone can name, from the brief's scope and the scoping notes. File each as an issue with a one-line problem, labelled `type:feature` and `status:needs-grilling`; one line is enough. Order them by the brief's "What working means": the feature that moves the first measure comes first.

The phase is done when every feature in the brief's scope has an issue and the person agrees the order. Grill one or two features ahead of the agents, not all at once: hand the first to `grill-plan`.
