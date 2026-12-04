# Set up the factory in an organisation

What an organisation owner and an agent do to run the factory. A person does every step marked **Person**, in one sitting; the agent does the rest with [`scripts/setup-org.ps1`](../../scripts/setup-org.ps1). Secrets go from the person straight into GitHub, so the agent never sees them.

The setup script is a draft that has not yet run against a real organisation, so read what it reports. On a personal account, as this factory runs today, see [On a personal account](#on-a-personal-account).

## What you end up with

- **The factory repository** (`<org>/factory`): the organisation's copy of [viktoria-loe/Agentic-SDLC](https://github.com/viktoria-loe/Agentic-SDLC), with its history. It holds the factory's logic (`.github/workflows/factory-*.yml`), the skills (`.github/skills/`), the scripts and this guide. Its `stable` branch is what every factory repository runs; a person moves it with **Promote to stable**. It also runs the factory on itself, from `master`, so a change is tried here before it is promoted.
- **The template** (`<org>/factory-template`): what a new factory repository starts with. That is its own settings and documents (`AGENTS.md`, `CODEOWNERS`, the merge policy, the issue and pull request templates), the two required checks (`pr-shape`, `dependency-review`), and one short caller per factory workflow, which calls the factory repository's at `stable`.
- **Each factory repository:** made from the template. It never copies the factory's logic, so it never falls behind: a promotion reaches every repository at once. Its skills arrive by the skills sync, because the Copilot cloud agent reads them from the repository. Its own settings and documents are its own; they may drift from the template, and that is fine.
- **Each project's board:** a GitHub Project linked to the repository, where people see what is where and what needs them. Each project has its own; the factory never reads it, because a ticket's stage is its `status:` label. An overview across projects is one more board a person can make; nothing here builds it.

## Before you start

GitHub Team or Enterprise with Copilot Business. For private repositories, also GitHub Code Security (dependency review, CodeQL) and Secret Protection (secret scanning), or run the script with `-NoSecurityAddOns`, which leaves those checks out. Private repositories pay for Actions minutes; the Copilot watcher can wait 150 minutes and the merge gate's wake up to the hold.

## Person (an organisation owner), once

1. Copilot policies: the cloud agent and Copilot CLI on; fine-grained tokens allowed for the organisation.
2. A service account: a GitHub user for the factory, a member with write access to the factory repositories and a Copilot seat. Its tokens replace a developer's, so no developer is the author of Copilot's pull requests, and any developer can approve them.
3. Two GitHub Apps owned by the organisation, webhook off, installed on all repositories or on the factory repository and every factory repository. The **factory App** gets contents, pull requests, issues and actions read and write; it marks Copilot's drafts ready, merges tier 0, and reads the factory repository from the others. The **reviewer App** gets contents, pull requests and issues read and write. For each, make a key under Credentials → Key pairs → New key; a `.pem` file downloads. A new key does not turn off the old ones, so a lost key is replaced, not recovered.
4. The service account's two fine-grained tokens, with the organisation as resource owner. The first, for the factory repositories, has actions, contents, issues and pull requests read and write: it assigns Copilot, asks it for fixes and opens the skills sync pull request. The second has only the Copilot Requests permission: the reviewer signs in with it. Regenerating a token turns its old value off at once.
5. Organisation secrets, shared with the factory repository and every factory repository: `FACTORY_APP_PRIVATE_KEY`, `REVIEWER_APP_PRIVATE_KEY`, `COPILOT_ASSIGN_TOKEN` and `COPILOT_REVIEW_TOKEN`. A key goes in with `Get-Content -Raw key.pem | gh secret set FACTORY_APP_PRIVATE_KEY --org <org> --visibility selected --repos <names>`; for a token, `gh secret set` asks for the value. Organisation variables, shared the same way: `FACTORY_APP_CLIENT_ID`, `REVIEWER_APP_CLIENT_ID` and `REVIEWER_APP_SLUG`.
6. A team for `CODEOWNERS` and `hold_notify`, for example `factory-owners`.
   A **first board** for the agent to copy: a GitHub Project with Status set to To do, In progress and Done; a Board view filtered `is:issue -label:"track:factory"` and a Needs a person view filtered `is:open label:"status:triage","status:needs-grilling","status:blocked","needs-person"`; and the built-in workflows added or reopened → To do, pull request linked → In progress, closed or merged → Done. The API cannot make views or built-in workflows, so this one is made in the web page; later boards are copies. `status:waiting` is left out of Needs a person on purpose: a waiting ticket needs nothing from a person until its blocker closes, and then the factory comments on it.
7. Claude Code's managed settings (the claude.ai admin console, MDM or `managed-settings.json`), so every developer runs the skills the agents run:

   ```json
   {
     "extraKnownMarketplaces": {
       "agentic-sdlc": { "source": { "source": "github", "repo": "<org>/factory", "ref": "stable" }, "autoUpdate": true }
     },
     "enabledPlugins": { "agentic-sdlc@agentic-sdlc": true }
   }
   ```

   The repository is private, so Claude Code fetches it with each developer's own git credentials, and each needs read access.

## Agent (signed in as an owner)

Run `./scripts/setup-org.ps1 -Org <org> -Team <team> -WhatIf` from a clone of the reference, read what it would do, then run it without `-WhatIf`. It checks the person steps it can see (the team, secrets and variables) and stops with a list if any is missing. Then, skipping anything already done:

1. A custom property `factory` (true or false) on the organisation, and an organisation ruleset on every default branch where it is true: pull requests with a code owner's review and the last push approved, stale approvals dismissed, conversations resolved, `pr-shape` and `dependency-review` required, and a CodeQL rule. Admins may bypass for pull requests. The script asks **solo or team** first (`-People`, default team): solo drops the code owner's review and last-push approval, for organisations where one person maintains each repository and could otherwise merge only with the bypass. The answer goes into the template's `merge-policy.yml` as `people:`, and `check-setup.ps1` holds the ruleset to it.
2. The factory repository: the reference's `master` with its history and the team written in, its Actions shared with the organisation, `factory` set to true, its workflows registered, and **Promote to stable** run once, which creates `stable`. `stable` is kept from deletion.
3. The template, from the factory repository's files (`Get-TemplateFiles` in the script), with its callers pointed at the factory repository's `stable` and the team written in.
4. With `-Repo <name>`: a factory repository from the template, its workflows registered, `factory` set to true, the labels, the security settings, and access to the organisation's secrets and variables.
   With `-CopyProjectFrom <org>/<number>` (the first board), the repository also gets its own board: a copy, titled with its name and linked to it. A person then turns on its **auto-add** in the web page (Workflows → Auto-add to project → the repository, filter `is:issue,pr is:open`), the one part a copy does not keep.

Then, **person, once more:** a **promote App**, owned by the organisation, with contents read and write, installed on the factory repository alone. Set its client ID as that repository's variable `PROMOTE_APP_CLIENT_ID` and a key as its secret `PROMOTE_APP_PRIVATE_KEY`, and the agent runs the script again with `-PromoteAppId <the App's ID>`. Only that App can then move `stable`, and Promote to stable pushes as it.

## Check it works

1. `pwsh ./scripts/check-setup.ps1 -Repo <org>/<repository>`, for the factory repository and each factory repository. It only reads, and reports PASS, WARN, SKIP or FAIL, with the fix for each: registered workflows; branch rules and required checks; secrets, variables and labels; security settings; a caller for every factory workflow, at `stable`; the skills release; the factory repository's own protection; and a linked board. Nothing may fail. Most of what went wrong on ai-bids-agentic-sdlc looked done and was not; this finds those. `setup-check.yml` runs it every Monday and keeps one issue open while anything fails.
2. Run the skills sync by hand: `gh workflow run skills-sync.yml --repo <org>/<repository>`. It opens a pull request with the skills, and the merge gate merges it after the hold.
3. File a one-line `risk:low`, `route:agent` ticket, triage it to `status:ready`, and watch it reach a merge with no one touching it. That is the real check. On ai-bids-agentic-sdlc it took 35 minutes, 30 of them the hold.

The setup does not check, because no API shows them: that both Apps are installed on the new repositories, and that the Copilot cloud agent is allowed in them.

If `gh workflow list` misses a workflow file, push a commit that adds a trailing blank line to it, before `factory` is true (the ruleset then blocks pushes to `master`). The script does this itself. Workflows from a repository's first push can come out unregistered ([evidence](github-quirks.md#workflows-from-a-repositorys-first-push-may-be-unregistered)).

## Change the factory

A change to the factory is a pull request to the factory repository, which a person merges: everything under `.github/` needs a person. It runs on the factory repository itself from `master` at once. To release it to every factory repository, a person runs **Promote to stable** (`gh workflow run promote.yml --repo <org>/factory`), optionally with a commit; to roll back, promote an earlier commit with `allow-rollback`. Promote also starts the skills sync in every repository the factory App is installed on, because GitHub runs few scheduled syncs ([evidence](github-quirks.md#scheduled-runs-mostly-never-happen)).

A change to a factory repository's own settings or documents (its `AGENTS.md`, the merge policy, a caller's schedule) is a pull request there.

`pwsh ./scripts/tests/setup-org.tests.ps1`, `check-setup.tests.ps1` and the `node` tests in `scripts/tests/` run on every pull request to the factory repository that changes a script, a workflow or a skill (`tests.yml`).

Still to test in an organisation: the whole script; a private factory repository's workflows called from another private repository; the reviewer signing in with `GITHUB_TOKEN` and `copilot-requests: write` instead of a token; and whether one service account's Copilot seat covers all factory repositories.

## After setup: start the project

The factory works on an empty repository, but agents should not take product tickets until the steps below are done. All of them are `route:human`: a person works them with Claude Code, using the `start-project` skill. It finds the step the repository has reached and runs that one, so it can be picked up again days later.

1. **Scoping call, before any grilling.** About an hour with a sponsor, the person who owns today's process, a content or subject expert, a security or data owner, and the factory owner. Walk through the last real piece of the work from start to finish, then settle: the problem and who has it; the first users and the task each does today; where the content and data live and what may not leave; the constraints (tools it must fit, where it may run, budget, dates); what a first version does and does not do; and one measure of success with today's number. Notes go in a table of topic, answer, open question and owner. A project name alone gives the grilling nothing to test (found 30 November on ai-bids-agentic-sdlc).
2. **Grill the brief** from the call notes: the problem, who it is for, what "working" means, what is out of scope, the constraints. Save it as `docs/plans/0001-product-brief.md` by pull request. It makes no tickets.
3. **Record the architecture decisions** in `docs/architecture/`, one per decision, starting with the stack. A question nobody can answer yet becomes a `type:spike` ticket.
4. **Make the repository say what "working" means:**
   - a workflow that builds the project and runs its tests on every pull request, with its job a required check in a repository ruleset of its own (the organisation ruleset also covers repositories with no tests yet, and a required check that never runs blocks every merge);
   - the install, build, lint, test and run commands in `AGENTS.md`;
   - `copilot-setup-steps.yml` with the same install steps.

   Until the test job is required, nothing runs the project's tests before a merge. The merge gate waits for every check that runs, but only a required check must run, and only the ruleset holds a person's merge to it.
5. **Walking skeleton:** an app that builds, runs and passes one test, with that CI job green.
6. **First feature:** grill it into a feature issue and tickets with acceptance criteria, files in scope and a risk tier, then triage them to `status:ready`. Grill one or two features ahead of the agents, not all at once.

## On a personal account

This is how we run today: [viktoria-loe/Agentic-SDLC](https://github.com/viktoria-loe/Agentic-SDLC) is the factory repository and [ai-bids-agentic-sdlc](https://github.com/viktoria-loe/ai-bids-agentic-sdlc) is the first project repository, both on one person's account. It works like the organisation setup, with these differences:

- **Both repositories are public.** A private repository on a personal account needs GitHub Pro for the ruleset, and has no dependency review, CodeQL or secret scanning.
- **No service account.** Copilot's pull requests carry the owner's name, and nobody can approve their own pull request. A **team** repository's owner merges the tier 1 ones with the ruleset's admin bypass; a **solo** one (`people: solo`, step 5) merges them without it.
- **`stable` is only kept from deletion.** A personal account's ruleset cannot name the workflow's own token, so there is no promote App; only the owner has write access.
- **No setup script makes the repository.** The steps below are by hand, with `scripts/new-project-files.ps1` for the files.

**Person, once (the factory repository and the first project):** the two Apps on the account, webhook off, installed on the factory repository and each project repository, permissions as in the organisation steps; the two fine-grained tokens with access to the same repositories; a Copilot plan with the cloud agent on for each project repository; and the first board, made in the web page as in the organisation steps.

**For each new project repository:**

1. **Person:** add the new repository to both Apps' installations and both tokens' repository access, allow the Copilot cloud agent in it, and set its four secrets (`gh secret set <name> --repo <owner>/<repository>`; a key goes in with `Get-Content -Raw key.pem | gh secret set FACTORY_APP_PRIVATE_KEY --repo <owner>/<repository>`).
2. **Agent:** create it public with `master` as its default branch. In a clone of it, run `./scripts/new-project-files.ps1 -Dest <the clone>` from a clone of the factory repository. It writes the template's files with each workflow a caller of the factory's at `stable`, and keeps the project's own `README.md`, `docs/plans/` and `docs/architecture/`. Push to `master`, before the ruleset exists. A project that was a full copy of the factory also deletes its `scripts/` (ai-bids-agentic-sdlc did, in #17).
3. **Agent:** check `gh workflow list` lists every workflow file; for any missing, push a commit that adds a trailing blank line to it ([evidence](github-quirks.md#workflows-from-a-repositorys-first-push-may-be-unregistered)).
4. **Agent:** the variables `FACTORY_APP_CLIENT_ID`, `REVIEWER_APP_CLIENT_ID` and `REVIEWER_APP_SLUG` (the same values as the factory repository's); the labels (`./scripts/setup-labels.ps1 -Repo <owner>/<repository>`); and the settings: the Actions token read-only by default, Dependabot alerts and security updates, secret scanning and push protection, and CodeQL default setup.
5. **Person:** say solo (one person maintains the repository) or team (a second person approves). **Agent:** set `people:` to it in the repository's `.github/merge-policy.yml` (the copied file says whatever the factory repository says, solo today), and copy the `master` ruleset from the factory repository's with its two approval rules set to match, `true` for team and `false` for solo: `gh api repos/viktoria-loe/Agentic-SDLC/rulesets/27721238 --jq '{name, target, enforcement, bypass_actors, conditions, rules: (.rules | map(if .type == "pull_request" then .parameters.require_code_owner_review = <true|false> | .parameters.require_last_push_approval = <true|false> else . end))}' | gh api -X POST repos/<owner>/<repository>/rulesets --input -`. A solo repository's maintainer then merges without the bypass.
6. **Agent:** the board, copied from the first one and linked: `gh project copy <number> --source-owner <owner> --target-owner <owner> --title <repository>`, then `gh project link <new number> --owner <owner> --repo <owner>/<repository>` (gh needs the project scope). **Person:** turn on its auto-add in the web page (Workflows → Auto-add to project → the repository, filter `is:issue,pr is:open`).
7. Check it works as in the organisation steps: `check-setup.ps1` with nothing failing, then the skills sync by hand (`gh workflow run skills-sync.yml --repo <owner>/<repository>`), then one small `risk:low`, `route:agent` ticket from ready to merged. ai-bids-agentic-sdlc was checked this way on 1 December (its #17 to #20).

Developers add the skills to Claude Code once: `claude plugin marketplace add viktoria-loe/Agentic-SDLC#stable`, then `claude plugin install agentic-sdlc@agentic-sdlc`.
