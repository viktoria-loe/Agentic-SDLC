# How the factory works

Work arrives as GitHub issues, one ticket each. People plan the tickets and decide the exceptions; agents build them; the factory's workflows move them along and merge what is safe to merge. This page is the whole picture. [AGENTS.md](../../AGENTS.md) is how an agent works a ticket, the [merge policy](../../.github/merge-policy.yml) is what may merge without a person, and [SETUP.md](SETUP.md) is how to set the factory up.

## A ticket's path

```mermaid
flowchart LR
  T["Filed<br/>status:triage"] -->|"a person plans and routes it"| R["status:ready"]
  T -.->|"too vague"| G["status:needs-grilling"] -.-> T
  T -.->|"a blocker is open"| W["status:waiting"] -.->|"blocker closed: a person moves it"| R
  R -->|"route:agent: the dispatcher assigns Copilot"| P["status:in-progress<br/>Copilot builds a draft"]
  R -->|"route:human"| H["A person builds it<br/>with Claude Code"]
  P -->|"mark-ready"| V["status:in-review<br/>the reviewer reviews"]
  H --> V
  V -->|"changes needed: Copilot fixes, at most 3 rounds"| P
  V -->|"passes"| M{"merge gate"}
  M -->|"tier 0, after the hold"| D["merged by the factory"]
  M -->|"tier 1"| N["needs-person:<br/>a person merges"]
```

1. **Triage** (`status:triage`). A person reads the ticket, makes sure it has acceptance criteria, files in scope and a risk tier, and routes it: `route:agent` or `route:human`. One that is too vague to build goes to `status:needs-grilling` for a planning session. In Claude Code, the `triage` skill walks a person through the queue one ticket at a time: a card with the ticket's suggested labels, checks and a recommendation; labels set only on the person's yes; `status:ready` only once no blocker is open, and `status:waiting` until then; and a triage record on each issue saying what was decided and why.
2. **Ready** (`status:ready`). For a `route:agent` ticket, the dispatcher assigns the Copilot cloud agent and moves it to `status:in-progress`. A `route:human` ticket is worked by a person with Claude Code.
3. **In progress.** Copilot opens a draft pull request and builds it. Copilot never marks its own draft ready, so `mark-ready` does that when Copilot finishes, and moves the ticket to `status:in-review`.
4. **In review** (`status:in-review`). The factory's reviewer reviews every pull request against the ticket. If it needs changes, it opens review threads and Copilot is asked to fix them. After three rounds a person takes over.
5. **Merge.** The merge gate decides who merges: the factory (**tier 0**) or a person (**tier 1**). Tier 0 is a pull request that closes a `risk:low` ticket (not a spike), with green checks, a passing review, no open thread, at most 400 changed lines, and no factory file (`.github/`, `.claude/`, `AGENTS.md`, `CLAUDE.md`) or path the merge policy reserves for a person. The gate posts a notice and waits 30 minutes, **the hold**, so anyone can add the `hold` label to stop it. Everything else gets `needs-person`, and a person merges it. Who approves first is the merge policy's `people:`: in a **team** repository a code owner other than the author approves; a **solo** one has one maintainer, who merges without a second approval, since nobody can approve their own pull request.

A ticket that is stuck goes to `status:blocked` with a note on what it needs.

A ticket triaged while a blocker is still open gets its route, risk and track labels and moves to `status:waiting`, with a triage record saying "waiting on #n". When a blocker closes, the factory comments on the waiting ticket, naming any blocker still open; once none is, a person moves it to `status:ready`, by hand or by asking an agent to run triage. The factory never sets `status:ready` itself.

A feature issue (`type:feature`) leaves `status:needs-grilling` once `write-tickets` has filed its tickets: the skill asks the person to take the label off. After that it has no `status:` label; its tickets carry the stages.

## Where people look

Each project has its own **board**, a GitHub Project linked from the README. Its views show the work by stage, and its **Needs a person** view lists every ticket to triage, grill or unblock and every pull request the merge gate handed to a person. The board's Status column (To do, In progress, Done) is kept by GitHub's own automations and the cards show the `status:` labels; the factory itself reads only the labels, so the board can change without breaking anything. Every Monday the weekly digest adds the week's record (below).

## Labels

| Label | Means | Set by |
| --- | --- | --- |
| `status:triage` | Filed; no person has reviewed it yet | the issue form |
| `status:waiting` | Triaged; waiting on an open blocker (its "Blocked by" line) | a person at triage |
| `status:needs-grilling` | Needs a planning session before it can be built | a person |
| `status:ready` | Planned and routed; can be started | a person |
| `status:in-progress` | Being built | the dispatcher, or a person |
| `status:in-review` | Its pull request is in review | mark-ready, or a person |
| `status:blocked` | Stopped; needs a decision from a person | an agent or a person |
| `route:agent` / `route:human` | Who builds it: Copilot, or a person locally | a person at triage |
| `risk:low` / `risk:medium` / `risk:high` | The risk tier; only `risk:low` can merge without a person | a person at triage |
| `type:feature` | A parent issue whose sub-issues are built, not it | a person |
| `type:spike` | Exploration only; its pull request never merges | a person |
| `track:product` / `track:factory` | Work on the product, or on the factory itself | whoever files it |
| `origin:agent` | Filed by an agent that found it while working on something else | an agent |
| `needs-person` | On a pull request: the merge gate wants a person | the merge gate |
| `hold` | On a pull request: stops an automatic merge | anyone |

A closed ticket has no `status:` label; the factory removes it.

The labels a person sets at triage are gates: `status:ready` with `route:agent` starts Copilot. So a local agent asks before it opens one. With the factory's Claude Code plugin installed, its approval hook (`.github/hooks/gate-approval.mjs`) stops Claude Code and asks a person before it adds or removes `status:ready`, `route:*` or `risk:*`, removes `hold`, closes an issue or merges a pull request. Filing issues with `status:triage`, commenting and reading need no approval. The hook reads the commands Claude Code runs and its GitHub MCP calls, but not what a script it runs does inside, so it keeps an agent's habits in line; it is not a security boundary.

## Where the factory lives

The factory's logic lives in one place, the factory repository: the workflows (`.github/workflows/factory-*.yml`), the skills (`.github/skills/`) and the scripts. Its `stable` branch is what every factory repository runs. Each factory repository has only short callers that run the factory repository's workflows at `stable`, and the skills, which the skills sync copies in because Copilot reads them from the repository. A person releases a change to every repository at once by running **Promote to stable** in the factory repository.

Each repository keeps its own settings and documents: this page, `AGENTS.md`, the merge policy, `CODEOWNERS` and the templates.

## How the factory improves itself

Every Monday the setup check opens an issue if anything has drifted or broken, and the weekly digest writes one issue with the week's record. The digest starts with the numbers the factory is judged by, counted over the agents' pull requests: how many merged, how many with no person stepping in, hours from a ticket becoming ready to its merge, and reverts of pull requests the reviewer passed. It then lists what merged, what was closed or sent back, where a person stepped in, and what waits on a person.

A person reads the digest and files at most three changes with the **Factory improvement** issue form. Each names the failure and its evidence, the part that failed, where the change goes (a check first, AGENTS.md last), a case that reproduces it, and the number it should move. Next week's digest closes this week's.

**The factory changes only for a reason it has seen** (from 1 December 2026). A change to the factory needs a real ticket or the digest to show it is needed: a failure, a person stepping in, a revert. Ideas without that wait until the product's tickets show them. A step or workflow that works around GitHub or Copilot behaviour also needs an entry in [github-quirks.md](github-quirks.md) with its evidence: a GitHub Docs page, or runs and pull requests where it happened. Without evidence it goes, or gets a test first.
