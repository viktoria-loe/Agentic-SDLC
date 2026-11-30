# Set up the factory from nothing

Everything an agent needs to rebuild this factory, as it ran on 30 November 2026. A person does every step marked **Person**, in one sitting; the agent does the rest. Secrets go from the person straight into GitHub, so the agent never sees them.

The two reference repositories hold every file to copy: [viktoria-loe/Agentic-SDLC](https://github.com/viktoria-loe/Agentic-SDLC) (the factory) and [viktoria-loe/agentic-skills](https://github.com/viktoria-loe/agentic-skills) (the shared skills).

## Version A: personal account

**Before you start.** This is how we run today: both repositories public. A private repository on a personal account needs GitHub Pro for the ruleset, and loses dependency review, CodeQL and secret scanning, which are organisation add-ons for private repositories; drop the `dependency-review` check and the code scanning rule. Private repositories also pay for Actions minutes, and the Copilot watcher can wait 150 minutes. The skills repository must be public unless both repositories are private, with the skills repository's Actions access set to the owner's repositories.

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

1. Copy the skills repository's files and push them to `main`; run Promote to stable once, which creates `stable`.
2. Copy the factory repository's files (`AGENTS.md`, `CLAUDE.md`, `README.md`, `docs/`, `scripts/`, everything under `.github/`) and push them to `master` before the ruleset exists. Leave out this file and `scripts/setup-org.ps1`, and point the SETUP.md link in `docs/factory/README.md` at the reference repository's copy: a copied guide goes stale as soon as the reference changes (ai-bids-agentic-sdlc's was one change behind within a day). Replace the old owner in `.github/CODEOWNERS`, `.github/merge-policy.yml` (`hold_notify`, `skills_repository`), `.github/workflows/skills-sync.yml`, `scripts/setup-labels.ps1` (its default repository) and the Project link in `README.md`. Then push a second commit to `master` that changes every file in `.github/workflows/`; a trailing blank line is enough. GitHub does not register workflows that arrive in a repository's first push, so the dispatch-only and scheduled ones would never run (found 30 November: a later push that left them unchanged, and a branch that changed them, registered nothing). Check with `gh workflow list`: it should show all eleven.
3. Run `scripts/setup-labels.ps1`, and set the variables `FACTORY_APP_CLIENT_ID`, `REVIEWER_APP_CLIENT_ID` and `REVIEWER_APP_SLUG`. Copy an existing factory Project and link it: `gh project copy <number> --source-owner <owner> --target-owner <owner> --title <repository>`, then `gh project link <new number> --owner <owner> --repo <owner>/<repository>` (gh needs the project scope). The copy keeps the views, their filters, the Status options and the built-in workflows (checked 30 November).
4. Repository settings: the Actions token read-only by default; Dependabot alerts and security updates, secret scanning and push protection, and CodeQL default setup on.
5. The `master` ruleset: pull request required with a code owner's review, approval of the most recent push, stale approvals dismissed, conversation resolution, required checks `dependency-review` and `pr-shape`, and a CodeQL rule (high or higher, or an error, blocks); admins may bypass for pull requests.
6. Check it works: run the skills sync by hand and watch the merge gate merge it after the hold (when the skills are already at `stable`, it runs and opens nothing). Then file a one-line `risk:low`, `route:agent` ticket, triage it to `status:ready`, and watch it reach a merge with no one touching it. On ai-bids-agentic-sdlc this took 35 minutes, 30 of them the hold.

**Once there is a stack, before agents take product tickets:** add a workflow that builds the project and runs its tests on every pull request, and make its job a required check in the `master` ruleset beside `dependency-review` and `pr-shape`. Fill in the commands in `AGENTS.md`, and add `copilot-setup-steps.yml`. Until then nothing runs the project's tests. The merge gate waits for every check that runs, but only a required check must run, and only the ruleset holds a person's merge to it.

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

**Agent (signed in as an owner), then:** run [`scripts/setup-org.ps1`](../../scripts/setup-org.ps1), first with `-WhatIf`. It checks the team, secrets and variables from the person's steps, then does steps 1 to 4 below, skipping any already done; `-Repo <name>` adds one factory repository, and `-NoSecurityAddOns` leaves out the paid checks. It is a draft that has not been run against a real organisation, so read what it reports. By hand, it is:

1. A custom property `factory` (true or false) on the organisation, and an organisation ruleset on each default branch where `factory` is true, with the rules from version A.
2. The skills repository, private, with its Actions access set to repositories in the organisation; push `main` and promote to `stable`.
3. A `factory-template` repository holding the factory files, without this guide or the setup script (its README links to the reference copy), with the team in `CODEOWNERS` and `hold_notify`, and the organisation's skills repository in `merge-policy.yml` and `skills-sync.yml`.
4. Each new factory repository: create it from the template; push a commit to `master` that adds a trailing blank line to each workflow GitHub has not registered (a repository made from a template gets its workflows in its first commit; see version A, step 2), and check `gh workflow list`; only then set `factory` to true, because the ruleset blocks pushes to `master`. Run the label script, and turn on the security settings (or apply an organisation security configuration).
5. Check it works, as in version A.
6. Once the repository has a stack, add its test check as in version A, in a repository ruleset of its own. The organisation ruleset also covers repositories with no tests yet, and a required check that never runs blocks every merge.

The script does step 4's registration commit itself: it compares the files in `.github/workflows/` with the workflows GitHub lists, touches only the missing ones, and waits up to two minutes for them to appear. If `factory` is already true, it warns instead, and the commit goes in by pull request. Whether a template-created repository really lacks its workflows is still to be seen in an organisation; when nothing is missing, the script pushes nothing.

Still to test in an organisation: the reviewer signing in with `GITHUB_TOKEN` and `copilot-requests: write` instead of a token, and whether one service account's Copilot seat covers all factory repositories.
