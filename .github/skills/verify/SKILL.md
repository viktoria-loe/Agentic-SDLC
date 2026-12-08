---
name: verify
description: Prove every acceptance criterion of a factory pull request with real output before it goes to review, show the result the ticket asks for from a run on synthetic data, and write that evidence into the pull request, with a screenshot where a picture is quicker to check. Use before handing a pull request over, or when asked whether work is done.
---

# Verify

Evidence is output you produced in this session, never a description of what should happen. You are done when every goal in the pull request has evidence under **Evidence**, the result the ticket asks for is shown, and every check the repository runs has passed on the last commit.

## Steps

1. Pull the latest commit of the branch, so you verify what reviewers will see.
2. Run the repository's build, lint, type check and tests (see "How to verify work" in `AGENTS.md`). Fix any failure; a failure is never skipped or silenced.
3. For each goal, show that its criterion holds: the command you ran and its real output, or the test that proves it. Run the app where the criterion is about behaviour. Add a screenshot where a picture is quicker to check (see Pictures).
4. Show the result the ticket's **Result to show** asks for (see Result).
5. Under **Evidence**, give one entry per goal with that proof, and the commit it ran on.
6. Read your evidence against the criteria once more. A goal whose evidence does not show its criterion is unticked again.

## What counts

- A passing test that would fail without the change.
- A command and its output, copied, not retyped.
- A link to the workflow run, with the commit it ran on.
- A screenshot beside that text, attached as below.

A sentence such as "works as expected" is not evidence.

## Result

Tests show the code passes its tests; the result shows a person what the change does. Where the ticket's **Result to show** names one (anything but "None"):

1. Run the change the way a person would use it (the command, the page, the job) on synthetic or fixture data only: the repository's fixtures or sample data, or data you make up. Never real data or anything from a private source. If the change cannot run without it, stop (see Stuck in `work-ticket`).
2. Put the result first under **Evidence**, headed **Result**: the command and its real output, copied; a short sample file pasted in a code block; a screenshot for a change people see (see Pictures). Where a fake stands in for an outside service, say so.
3. A sample file too long to paste (a report, a spreadsheet) is committed under `docs/evidence/<pull request number>/`, under 200 KB, and linked pinned to its commit as for a picture, with its first lines pasted beside the link.

Test names and pass counts are not a result. The result comes beside the test evidence, never instead of it.

### When you cannot edit the description

Some builders cannot change the pull request description once it is open (Copilot's cloud agent). Commit the result under `docs/evidence/<pull request number>/`, where the reviewer sees it in the diff, and reply in a review thread with the command, its output and the links. A person moves it under **Evidence** before merge.

## Pictures

A person can check some things at a glance that take minutes to read as text. Add a screenshot for:

- a change people see: a page, a screen, a rendered report or chart. Always.
- terminal output whose layout is the point (a table, colours, progress) or that is too long to read quickly.
- a workflow run's page, when the criterion is that the run did something.

The text stays under **Evidence** as well, so it can be searched and quoted: a picture is added, never instead. Short output, test results and diffs need no picture.

Never show a secret or token, private data (real tender documents, anything from a private source) or a person's name: the image is as public as the repository. Run on fixtures or sample data, and crop to the part that shows the criterion.

### How to attach one

`gh` cannot upload an image, so commit it to the branch:

1. Take a PNG with the tool you have: your browser tool (Copilot's cloud agent has one), or a headless browser on a URL or a local file, such as `msedge --headless --screenshot=shot.png --window-size=1000,700 <url or file>` (`chrome` or `chromium` take the same flags). For terminal output with no window to capture, write it into an HTML file inside `<pre>` and screenshot that.
2. Keep it under 200 KB: crop it, and set a window size that fits the content.
3. Commit it as `docs/evidence/<pull request number>/<what-it-shows>.png`. That folder is part of every pull request's scope.
4. Link it under **Evidence**, pinned to that commit so it still shows once the branch is gone: `![What it shows](https://github.com/<owner>/<repo>/blob/<commit sha>/docs/evidence/<n>/<file>.png?raw=true)`.

A screenshot your own tool has already put into the pull request counts too; do not commit it again.
