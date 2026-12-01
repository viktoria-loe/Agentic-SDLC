# Set up the factory from nothing

Everything an agent needs to rebuild this factory, as it ran on 30 November 2026. A person does every step marked **Person**, in one sitting; the agent does the rest. Secrets go from the person straight into GitHub, so the agent never sees them.

The two reference repositories hold every file to copy: [viktoria-loe/Agentic-SDLC](https://github.com/viktoria-loe/Agentic-SDLC) (the factory) and [viktoria-loe/agentic-skills](https://github.com/viktoria-loe/agentic-skills) (the shared skills).

## Version A: personal account

**Before you start.** This is how we run today: both repositories public. A private repository on a personal account needs GitHub Pro for the ruleset, and loses dependency review, CodeQL and secret scanning, which are organisation add-ons for private repositories; drop the `dependency-review` check and the code scanning rule. Private repositories also pay for Actions minutes, and the Copilot watcher can wait 150 minutes. The skills repository must be public unless both repositories are private, with the skills repository's Actions access set to the owner's repositories.

**Scripted:** for a new factory repository that reuses an existing skills repository, Apps and Project (as ai-bids-agentic-sdlc did), run [`scripts/setup-personal.ps1`](../../scripts/setup-personal.ps1) from a clone of this repository, first with `-WhatIf`. It does the agent's steps below:
- It creates the empty repository first.
- It checks the person steps by looking for the four secrets. If any is missing, it lists exactly what to do, with each `gh secret set` command.
- It then copies the Project, pushes the files with the owner's names, pushes the registration commit, and sets the labels, variables, settings and ruleset.
- It ends with `check-setup.ps1`.

A person running it is asked for anything not passed, with a default offered (press Enter to reuse the reference's). An agent passes the values (`-Repo <name>` is the one without a default), is never asked, and gets exit code 2 when the person steps are still to do. Run it again afterwards: it skips what is done. A new skills repository, Apps or tokens are still made by hand, as below.

**Agent, first:** create the two empty repositories (the factory repository with default branch `master`, the skills repository with `main`), so the person has something to install the Apps on. The workflows expect `master`; with another name, change their `refs/heads/master` checks too.

**Person, once (about 30 minutes):**

1. Settings → Emails: keep the email address private, and block command-line pushes that expose it.
2. A Copilot plan that includes the cloud agent and Copilot CLI, with the cloud agent on for the factory repository.
3. Two GitHub Apps on the account, webhook off, each installed only on the factory repository. The **factory App** gets contents, pull requests, issues and actions read and write. The **reviewer App** gets contents, pull requests and issues read and write. For each, make a key in the App's settings under Credentials → Key pairs → New key; a `.pem` file downloads. A new key does not turn off the old ones, so a lost key is replaced, not recovered. Reusing the Apps from another factory repository: add the repository to each App's installation instead.
4. Two fine-grained tokens. The first is for the factory repository, with actions, contents, issues and pull requests read and write: it assigns Copilot, asks it for fixes and opens the skills sync pull request. The second has only the Copilot Requests permission: the reviewer signs in with it. Reusing the first token: add the repository to its repository access, which keeps its value. Regenerating a token turns its old value off at once, so set the new value on every repository that uses it.
5. Store the four secrets yourself with `gh secret set`: `FACTORY_APP_PRIVATE_KEY`, `REVIEWER_APP_PRIVATE_KEY`, `COPILOT_ASSIGN_TOKEN` and `COPILOT_REVIEW_TOKEN`. In PowerShell, a key goes in with `Get-Content -Raw key.pem | gh secret set FACTORY_APP_PRIVATE_KEY --repo <owner>/<repository>`; for a token, `gh secret set` asks for the value. Give the agent the two Apps' client IDs and the reviewer App's slug; these are not secret.
6. The Project's auto-add, in the web page: Workflows → Auto-add to project → the factory repository, filter `is:issue,pr is:open`, on. It belongs to a repository, so a copied Project does not have it. The agent makes the rest of the Project by copying an existing factory Project (agent step 3). With none to copy, set it up by hand (the API cannot make views or built-in workflows):
   - create it and link the factory repository;
   - set Status to To do, In progress and Done;
   - a Board view filtered `is:issue -label:"track:factory"`, and a Needs a person view filtered `is:open label:"status:triage","status:needs-grilling","status:blocked","needs-person"`; save each view;
   - built-in workflows: added or reopened → To do, pull request linked → In progress, closed or merged → Done.

**Agent, then:**

1. Copy the skills repository's files and push them to `main`, then push a second commit that adds a trailing blank line to each file in `.github/workflows/`: like the factory's (step 2), they are not registered from the first push, and Promote to stable cannot start until they are. Run Promote to stable once, which creates `stable`. Then protect both branches with rulesets: `main` takes changes by pull request only, with the `check` job required and no force push or deletion; `stable` is never deleted. A personal account cannot lock `stable` further: Promote pushes with the workflow's own token, which a ruleset cannot name, so only the owner should have write access to the skills repository.
2. Copy the factory repository's files (`AGENTS.md`, `CLAUDE.md`, `README.md`, `docs/`, `scripts/`, everything under `.github/`) and push them to `master` before the ruleset exists. Leave out the reference-only files (the `$ReferenceOnlyFiles` list in `scripts/setup-org.ps1`: this guide, the setup scripts and their tests), and point the SETUP.md link in `docs/factory/README.md` at the reference repository's copy: a copied guide goes stale as soon as the reference changes (ai-bids-agentic-sdlc's was one change behind within a day). Replace the old owner in `.github/CODEOWNERS`, `.github/merge-policy.yml` (`hold_notify`, `skills_repository`), `.github/workflows/skills-sync.yml`, `scripts/setup-labels.ps1` (its default repository) and the Project link in `README.md`. Then push a second commit to `master` that changes every file in `.github/workflows/`; a trailing blank line is enough. GitHub does not register workflows that arrive in a repository's first push, so the dispatch-only and scheduled ones would never run (found 30 November: a later push that left them unchanged, and a branch that changed them, registered nothing). Check with `gh workflow list`: it should list every file in `.github/workflows/`.
3. Run `scripts/setup-labels.ps1`, and set the variables `FACTORY_APP_CLIENT_ID`, `REVIEWER_APP_CLIENT_ID` and `REVIEWER_APP_SLUG`. Copy an existing factory Project and link it: `gh project copy <number> --source-owner <owner> --target-owner <owner> --title <repository>`, then `gh project link <new number> --owner <owner> --repo <owner>/<repository>` (gh needs the project scope). The copy keeps the views, their filters, the Status options and the built-in workflows (checked 30 November).
4. Repository settings: the Actions token read-only by default; Dependabot alerts and security updates, secret scanning and push protection, and CodeQL default setup on.
5. The `master` ruleset: pull request required with a code owner's review, approval of the most recent push, stale approvals dismissed, conversation resolution, required checks `dependency-review` and `pr-shape`, and a CodeQL rule (high or higher, or an error, blocks); admins may bypass for pull requests.
6. Check it works. First run `pwsh ./scripts/check-setup.ps1 -Repo <owner>/<repository>`. It only reads, and reports PASS, WARN or FAIL, with the fix for each, on:
   - registered workflows;
   - the branch rules and required checks;
   - secrets, variables and labels;
   - security settings;
   - the skills release, and whether each skill loads;
   - copied factory files against the reference;
   - the linked Project.

   Nothing may fail. Most of what went wrong on ai-bids-agentic-sdlc looked done and was not; this finds those. From then on, `.github/workflows/setup-check.yml` runs it every Monday and keeps one issue open while anything fails. It runs with the workflow's own token, which cannot see the secrets, variables or admin settings, so it skips those. At 07:07 on Mondays, `.github/workflows/weekly-digest.yml` writes the week's factory record into one issue for the gardening review: pull requests merged and how the reviewer judged them, what it sent back, where a person stepped in, what waits on a person, reverts and the setup check. The gardeners pick one to three changes from it and close it. `node scripts/tests/review-publish.test.mjs` passes. Run the skills sync by hand (when the skills are already at `stable`, it runs and opens nothing, which proves nothing about the merge gate). Then file a one-line `risk:low`, `route:agent` ticket, triage it to `status:ready`, and watch it reach a merge with no one touching it: that is the real check. On ai-bids-agentic-sdlc this took 35 minutes, 30 of them the hold.
7. Developers: each one adds the skills to Claude Code once, pinned to `stable`, so they run what the agents run: `claude plugin marketplace add <owner>/agentic-skills#stable`, then `claude plugin install agentic-skills@agentic-skills`. Claude Code does not read `.github/skills/` on its own.

## Version B: organisation

**Before you start.** GitHub Team or Enterprise with Copilot Business. For private repositories, also GitHub Code Security (dependency review, CodeQL) and Secret Protection (secret scanning), or drop those checks as in version A. The skills repository can stay private inside the organisation. Nothing here has been tried in an organisation yet.

**Person (an organisation owner), once:**

1. Copilot policies: the cloud agent and Copilot CLI on; fine-grained tokens allowed for the organisation.
2. A service account: a GitHub user for the factory, a member with write access to the factory repositories and a Copilot seat. Its tokens replace a developer's, so no developer is the author of Copilot's pull requests, and any developer can approve them.
3. The same two Apps, owned by the organisation and installed on the factory repositories (or all of them).
4. The service account's two fine-grained tokens, with the organisation as resource owner, permissions as in version A.
5. Organisation secrets and variables, set by the owner and shared with the factory repositories: the same four secrets and three variables.
6. A team for `CODEOWNERS` and `hold_notify`, for example `factory-owners`.
7. The organisation's Project auto-add, as in version A; the agent copies the Project itself with `gh project copy`.
8. Claude Code's managed settings (the claude.ai admin console, MDM or `managed-settings.json`): the skills repository as a known marketplace pinned to `stable`, with its plugin enabled, so every developer runs the skills the agents run. The JSON is in the skills repository's README. The repository is private, so Claude Code fetches it with each developer's own git credentials, and each needs read access.

**After the script's first run** (it creates the skills repository), once more:

9. A **promote App**, owned by the organisation, with contents read and write, installed on the skills repository alone. Set its client ID as that repository's variable `PROMOTE_APP_CLIENT_ID` and a key as its secret `PROMOTE_APP_PRIVATE_KEY`, then run the script again with `-PromoteAppId <the App's ID>`. It locks `stable` so only that App can move it, and Promote to stable pushes as the App. This is what a personal account cannot do.

**Agent (signed in as an owner), then:** run [`scripts/setup-org.ps1`](../../scripts/setup-org.ps1), first with `-WhatIf`. It checks the team, secrets and variables from the person's steps, then does steps 1 to 4 below, skipping any already done; `-Repo <name>` adds one factory repository, `-NoSecurityAddOns` leaves out the paid checks, and `-PromoteAppId` locks `stable` (person step 9). It is a draft that has not been run against a real organisation, so read what it reports. By hand, it is:

1. A custom property `factory` (true or false) on the organisation, and an organisation ruleset on each default branch where `factory` is true, with the rules from version A.
2. The skills repository, private, with its Actions access set to repositories in the organisation; push `main`, push the commit that registers its workflows, and promote to `stable`. Then its rulesets: `main` as in version A step 1, and `stable` kept from deletion, or, with the promote App set up, locked so only that App may update, force-push or delete it.
3. A `factory-template` repository holding the factory files, without this guide, the setup script or its tests (its README links to the reference copy), with the team in `CODEOWNERS` and `hold_notify`, and the organisation's skills repository in `merge-policy.yml` and `skills-sync.yml`.
4. Each new factory repository: create it from the template; push a commit to `master` that adds a trailing blank line to each workflow GitHub has not registered (a repository made from a template gets its workflows in its first commit; see version A, step 2), and check `gh workflow list`; only then set `factory` to true, because the ruleset blocks pushes to `master`. Run the label script, and turn on the security settings (or apply an organisation security configuration).
5. Check it works, as in version A.

Run `pwsh ./scripts/tests/setup-org.tests.ps1` in this repository after changing the script; `-Offline` skips its two live read-only checks.

The script does step 4's registration commit itself: it compares the files in `.github/workflows/` with the workflows GitHub lists, touches only the missing ones, and waits up to two minutes for them to appear. If `factory` is already true, it warns instead, and the commit goes in by pull request. Whether a template-created repository really lacks its workflows is still to be seen in an organisation; when nothing is missing, the script pushes nothing.

Still to test in an organisation: the reviewer signing in with `GITHUB_TOKEN` and `copilot-requests: write` instead of a token, and whether one service account's Copilot seat covers all factory repositories.

## After setup: start the project

The factory works on an empty repository, but agents should not take product tickets until the steps below are done. All of them are `route:human`: a person works them with Claude Code, using the `start-project` skill (in `.github/skills/` once the skills sync has run). It finds the step the repository has reached and runs that one, so it can be picked up again days later.

1. **Scoping call, before any grilling.** About an hour with a sponsor, the person who owns today's process, a content or subject expert, a security or data owner, and the factory owner. Walk through the last real piece of the work from start to finish, then settle: the problem and who has it; the first users and the task each does today; where the content and data live and what may not leave; the constraints (tools it must fit, where it may run, budget, dates); what a first version does and does not do; and one measure of success with today's number. Notes go in a table of topic, answer, open question and owner. A project name alone gives the grilling nothing to test (found 30 November on ai-bids-agentic-sdlc).
2. **Grill the brief** from the call notes: the problem, who it is for, what "working" means, what is out of scope, the constraints. Save it as `docs/plans/0001-product-brief.md` by pull request. It makes no tickets.
3. **Record the architecture decisions** in `docs/architecture/`, one per decision, starting with the stack. A question nobody can answer yet becomes a `type:spike` ticket.
4. **Make the repository say what "working" means:**
   - a workflow that builds the project and runs its tests on every pull request, with its job a required check in the `master` ruleset beside `dependency-review` and `pr-shape` (in an organisation, in a repository ruleset of its own: the organisation ruleset also covers repositories with no tests yet, and a required check that never runs blocks every merge);
   - the install, build, lint, test and run commands in `AGENTS.md`;
   - `copilot-setup-steps.yml` with the same install steps.

   Until the test job is required, nothing runs the project's tests before a merge. The merge gate waits for every check that runs, but only a required check must run, and only the ruleset holds a person's merge to it.
5. **Walking skeleton:** an app that builds, runs and passes one test, with that CI job green.
6. **First feature:** grill it into a feature issue and tickets with acceptance criteria, files in scope and a risk tier, then triage them to `status:ready`. Grill one or two features ahead of the agents, not all at once.

## Keep a factory repository current

Only the shared skills update themselves (the skills sync). Every other factory file in a factory repository is a copy, and it falls behind when the reference changes: ai-bids-agentic-sdlc missed a reviewer fix on the day it was set up. Until a sync for factory files exists, after each change to a factory file in the reference, bring it into every factory repository (and, in an organisation, the template) by pull request; a person merges it.

To find what is behind, run `pwsh ./scripts/check-setup.ps1 -Repo <owner>/<repository>`: its "Factory files current" line names each file that is missing or differs from the reference's `master`. It compares `.github/` (without `skills/`), `AGENTS.md`, `CLAUDE.md`, `docs/factory/` and `scripts/`. It leaves out the differences that are expected and stay:
- the owner names from version A step 2;
- the `README.md` and setup-guide links;
- the reference-only files;
- the trailing blank lines of the registration commit.

Copy each named file across. A workflow stays registered when its blank line goes.
