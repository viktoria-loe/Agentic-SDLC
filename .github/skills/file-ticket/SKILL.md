---
name: file-ticket
description: Record work found outside the current factory ticket as a new ticket for triage, with its evidence, instead of widening the pull request. Use when you notice a bug, gap or follow-up that the ticket you are working on does not ask for.
---

# File a ticket for found work

Found work goes to triage, where a person decides what happens to it. You are done when every item you found is either an issue in `status:triage` or listed under **Found work** in the pull request, and none of it changed this pull request beyond what `AGENTS.md` allows under Scope.

## Steps

1. **Check it belongs elsewhere.** If the ticket cannot be finished without it, and it stays within the ticket's files and risk tier, it is in scope: do it here and list it under **Scope added**. Everything else is found work.
2. **Look for a duplicate.** Search the open issues for its file, function and key words. If one exists, add a comment there with your new evidence and stop.
3. **Write it down**, so a person can triage it without asking you:
   - **Title**: what is wrong or missing, in a few words.
   - **What and where**: the file and line, or the page or command.
   - **How to see it**: the steps or command and the real output.
   - **Why it is out of this ticket's scope**: the ticket number and the reason.
   - **Suggested risk tier and route**, each with a one-line reason.
4. **File it**, with the labels `origin:agent` and `status:triage`.

## When you cannot file issues

Some builders can only work in their pull request (the Copilot cloud agent's GitHub access is read-only), and some teams keep tickets in Jira or Azure Boards. Then add a **Found work** list under **Handoff**, one entry per item with the fields from step 3. The reviewer or a person files each one in the tracker and links it there.
