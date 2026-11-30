# Working

Until the repository can say what "working" means, nothing runs the project's tests before a merge: the merge gate waits for every check that runs, but only a required check must run, and only the ruleset holds a person's merge to it. This phase makes the stack record's commands real. It is one pull request of factory files, so a person merges it; the ruleset change is a setting the person makes or approves.

## Steps

1. **The test workflow.** Add `.github/workflows/test.yml`: on every pull request and on push to `master`, one job named `test` that installs, builds, lints, type-checks and runs the tests with the commands from the stack and test strategy records. Give it `permissions: contents: read`. Keep the job name `test`: the required check matches it by name.
2. **`AGENTS.md`.** Replace each `_TODO_` under "How to verify work" with the real command, and fill in "Stack and commands" with a line pointing to the stack record.
3. **`copilot-setup-steps.yml`.** Add `.github/workflows/copilot-setup-steps.yml` with one job named `copilot-setup-steps` that checks out the repository and runs the same install steps, so Copilot starts with the tools installed. Check GitHub's current documentation for the keys that job allows.
4. **Run them.** The workflows must pass on the pull request before the ruleset requires them: a required check that never reports blocks every merge.
5. **Require the check.** Once the pull request is merged, add `test` to the required checks of the `master` ruleset, beside `dependency-review` and `pr-shape`. On a personal repository, edit the repository ruleset: read it with `gh api repos/<owner>/<repo>/rulesets`, add `{"context": "test", "integration_id": 15368}` to its `required_status_checks`, and `PUT` it back whole. In an organisation, add a repository ruleset for this repository alone: the organisation ruleset also covers repositories with no tests yet. Show the person the change before making it.

## Done

The phase is done when the pull request is merged, `gh api repos/<owner>/<repo>/rules/branches/master` lists `test` among the required checks, and `AGENTS.md` has no `_TODO_` left.
