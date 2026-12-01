# Agentic SDLC

An experiment in running software delivery as a factory on GitHub: agents build the software from planned tickets, and people plan the work, decide the exceptions and tend the factory's instructions, skills and checks.

- How agents and people work here: [AGENTS.md](AGENTS.md)
- Product brief: [docs/plans/](docs/plans/)
- Architecture and decisions: [docs/architecture/](docs/architecture/)

Work arrives as GitHub issues, one ticket per issue, written with the "Agent task" issue form. A ticket's stage is its `status:` label, so the issue list is the board:

- [Needs a person](../../issues?q=is%3Aopen+label%3Astatus%3Atriage%2Cstatus%3Aneeds-grilling%2Cstatus%3Ablocked%2Cneeds-person): to triage, to grill, blocked, or a pull request the merge gate handed over
- [Ready](../../issues?q=is%3Aopen+is%3Aissue+label%3Astatus%3Aready), [in progress](../../issues?q=is%3Aopen+is%3Aissue+label%3Astatus%3Ain-progress) and [in review](../../issues?q=is%3Aopen+is%3Aissue+label%3Astatus%3Ain-review)
