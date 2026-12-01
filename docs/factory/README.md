# How a ticket moves through the factory

- **Triage — `status:triage`:** A person reviews the ticket, plans and routes it, and moves buildable work to ready.
- **Ready — `status:ready`:** A person marks the ticket ready; `dispatcher.yml` assigns Copilot and starts work for `route:agent` tickets.
- **In progress — `status:in-progress`:** Copilot builds the ticket; `mark-ready.yml` marks its pull request ready for review and moves the ticket to in review.
- **In review — `status:in-review`:** `review.yml` reviews the pull request and sends it to a person after three fix rounds; `review-followup.yml` asks Copilot to fix requested changes.
- **Merged or closed — no `status:` label:** `merge-gate.yml` merges eligible tier 0 pull requests or routes tier 1 to a person; `ticket-closed.yml` removes status labels on other closures.

Tier 0 pull requests meet the merge policy and may be approved and merged by the factory when checks and review pass; tier 1 pull requests need a person to merge. Before an automatic merge, the factory gives people a 30-minute hold to add the `hold` label, which stops the merge.

See [AGENTS.md](../../AGENTS.md) for the agent workflow and [merge policy](../../.github/merge-policy.yml) for merge rules. To build the factory in a new repository, see [SETUP.md](SETUP.md).

## How the factory improves itself

Every Monday the setup check (06:23 UTC) opens an issue if anything has drifted or broken, and the weekly digest (07:07 UTC) opens one issue with the week's record. The record covers:

- what merged and how the reviewer judged it;
- what was closed without merging;
- CI red on the first push;
- what was sent back;
- how often people overruled the reviewer;
- where a person stepped in, and reverts.

A person reads the digest and files at most three changes with the **Factory improvement** issue form. Each change names the failure mode and its evidence, the part that failed, and where the change goes (a check first, AGENTS.md last). It also names a case that reproduces the failure, and the number it should move. Each improvement is then built like any other ticket. Next week's digest closes this week's.

A step or workflow that works around GitHub or Copilot behaviour needs an entry in [github-quirks.md](github-quirks.md) with its evidence: a GitHub Docs page, or runs and pull requests where it happened. Without evidence it goes, or gets a test first.
