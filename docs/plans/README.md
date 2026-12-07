# Plans

This folder holds the product brief, and nothing else: `0001-product-brief.md`, written once the product is chosen. A person and Claude Code grill the product (the problem, who it is for, what "working" means, what is out of scope, and the constraints), and the brief is merged here by pull request. It sets direction and makes no tickets. It is kept current: when something learned changes the problem, users, measures, scope or constraints, the `record-learning` skill updates it.

Feature plans do not live here. A feature is grilled into its feature issue (`type:feature`) with the `grill-plan` skill, and `write-tickets` writes its tickets as sub-issues of that issue. Nothing is committed until a ticket is picked up. See [AGENTS.md](../../AGENTS.md) and the [factory guide](../factory/README.md).
