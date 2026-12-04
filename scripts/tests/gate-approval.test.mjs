// Tests the approval hook in .github/hooks/gate-approval.mjs: for each tool call a local
// agent might make, does the hook ask a person first, or let it run?
// Gate actions (status:ready, route:*, risk:*, removing hold, closing an issue, merging a
// pull request) must ask. Everything else must pass with no decision.
// Run with: node --test scripts/tests/gate-approval.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { decide } from '../../.github/hooks/gate-approval.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const bash = command => decide('Bash', { command });

const ASK = [
  ['adds status:ready', 'gh issue edit 30 --add-label status:ready'],
  ['adds route and risk in one list', 'gh issue edit 30 --add-label "route:agent,risk:low"'],
  ['adds a gate label with =', 'gh issue edit 30 -R o/r --add-label=route:human'],
  ['removes a risk label', "gh issue edit 30 --remove-label 'risk:high'"],
  ['removes hold from a pull request', 'gh pr edit 38 --remove-label hold'],
  ['files an issue already ready', 'gh issue create -R o/r --title t --body b --label status:triage --label status:ready'],
  ['files with -l route:agent', 'gh issue create -t t -b b -l route:agent'],
  ['adds a label through the REST API', 'gh api -X POST repos/o/r/issues/30/labels -f "labels[]=route:agent"'],
  ['adds a label through the REST API, implicit POST', 'gh api repos/o/r/issues/30/labels -f labels[]=status:ready'],
  ['removes hold through the REST API', 'gh api -X DELETE repos/o/r/issues/38/labels/hold'],
  ['closes an issue', 'gh issue close 21 --reason completed'],
  ['closes an issue through the REST API', 'gh api -X PATCH repos/o/r/issues/21 -f state=closed'],
  ['merges a pull request', 'gh pr merge 38 --squash'],
  ['merges through the REST API', 'gh api -X PUT repos/o/r/pulls/38/merge'],
  ['merges through GraphQL', `gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: "x"}) { clientMutationId } }'`],
  ['adds labels through GraphQL', `gh api graphql -f query='mutation { addLabelsToLabelable(input: {labelableId: "x", labelIds: ["y"]}) { clientMutationId } }'`],
  ['hides in a chain', 'cd repo && gh issue list && gh issue edit 30 --add-label status:ready'],
  ['uses the full path to gh', '"/c/Program Files/GitHub CLI/gh.exe" issue edit 30 --add-label status:ready'],
  ['uses gh.exe in PowerShell', "& 'C:\\Program Files\\GitHub CLI\\gh.exe' pr merge 38"],
  ['puts -R before the command', 'gh -R o/r pr merge 38 --squash'],
  ['puts --repo= before the command', 'gh --repo=o/r issue edit 30 --add-label status:ready'],
  ['puts --repo before an API call', 'gh --repo o/r api -X PUT repos/o/r/pulls/38/merge'],
];

const PASS = [
  ['files an issue for triage', 'gh issue create -R o/r --title "[task] x" --body "y" --label status:triage'],
  ['adds a type label', 'gh issue edit 30 --add-label type:feature'],
  ['adds hold (stops a merge)', 'gh pr edit 38 --add-label hold'],
  ['moves a ticket to blocked', 'gh issue edit 30 --add-label status:blocked --remove-label status:in-progress'],
  ['lists ready issues', 'gh issue list -l status:ready --state open'],
  ['views an issue', 'gh issue view 30 --json labels'],
  ['comments', 'gh issue comment 21 --body "Closed by the person after review"'],
  ['reads labels through the REST API', 'gh api repos/o/r/issues/30/labels'],
  ['reads a pull request through the REST API', 'gh api repos/o/r/pulls/38'],
  ['quotes a merge command inside a body', 'gh issue create --label status:triage --body "the hook must ask before gh pr merge 38 --squash"'],
  ['quotes a gate label inside a body', 'gh issue create --label status:triage --body "then add --add-label status:ready at triage"'],
  ['writes a heredoc that mentions a merge', "gh issue comment 21 --body-file - <<'EOF'\nRun gh pr merge 38 when ready, and gh issue close 21.\nEOF"],
  ['runs git', 'git commit -m "gh pr merge is gated now" && git push'],
  ['runs the tests', 'node --test scripts/tests/gate-approval.test.mjs'],
];

for (const [name, command] of ASK) {
  test(`asks: ${name}`, () => {
    const d = bash(command);
    assert.ok(d, `expected a decision for: ${command}`);
    assert.equal(d.permissionDecision, 'ask');
    assert.match(d.permissionDecisionReason, /person/);
  });
}

for (const [name, command] of PASS) {
  test(`passes: ${name}`, () => assert.equal(bash(command), null, `expected no decision for: ${command}`));
}

test('the reason names what is being done', () => {
  assert.match(bash('gh issue edit 30 --add-label status:ready').permissionDecisionReason, /status:ready/);
  assert.match(bash('gh pr merge 38').permissionDecisionReason, /merge/i);
  assert.match(bash('gh issue close 21').permissionDecisionReason, /clos/i);
});

test('PowerShell commands are checked the same way', () => {
  assert.equal(decide('PowerShell', { command: 'gh issue edit 30 --add-label status:ready' }).permissionDecision, 'ask');
  assert.equal(decide('PowerShell', { command: 'gh issue view 30' }), null);
});

test('GitHub MCP tools: merging and gate labels ask, the rest pass', () => {
  assert.equal(decide('mcp__github__merge_pull_request', { owner: 'o', repo: 'r', pullNumber: 38 }).permissionDecision, 'ask');
  assert.equal(decide('mcp__github__issue_write', { method: 'update', issue_number: 30, labels: ['status:ready'] }).permissionDecision, 'ask');
  assert.equal(decide('mcp__github__issue_write', { method: 'update', issue_number: 21, state: 'closed' }).permissionDecision, 'ask');
  assert.equal(decide('mcp__github__issue_write', { method: 'create', title: 't', labels: ['status:triage'] }), null);
  assert.equal(decide('mcp__github__get_issue', { issue_number: 30 }), null);
});

test('other tools pass', () => {
  assert.equal(decide('Read', { file_path: 'README.md' }), null);
  assert.equal(decide('Edit', { file_path: 'x', old_string: 'gh pr merge', new_string: 'y' }), null);
});

test('the hook speaks the PreToolUse protocol on stdin and stdout', () => {
  const script = path.join(root, '.github/hooks/gate-approval.mjs');
  const ask = spawnSync(process.execPath, [script], {
    input: JSON.stringify({ hook_event_name: 'PreToolUse', tool_name: 'Bash', tool_input: { command: 'gh pr merge 38' } }),
    encoding: 'utf8',
  });
  assert.equal(ask.status, 0, ask.stderr);
  const out = JSON.parse(ask.stdout);
  assert.equal(out.hookSpecificOutput.hookEventName, 'PreToolUse');
  assert.equal(out.hookSpecificOutput.permissionDecision, 'ask');

  const pass = spawnSync(process.execPath, [script], {
    input: JSON.stringify({ hook_event_name: 'PreToolUse', tool_name: 'Bash', tool_input: { command: 'gh issue view 30' } }),
    encoding: 'utf8',
  });
  assert.equal(pass.status, 0, pass.stderr);
  assert.equal(pass.stdout.trim(), '');

  const broken = spawnSync(process.execPath, [script], { input: 'not json', encoding: 'utf8' });
  assert.equal(broken.status, 0, 'a hook that cannot read its input must not block every tool call');
});

test('hooks.json runs the script for Bash, PowerShell and MCP tools', async () => {
  const { default: fs } = await import('node:fs');
  const cfg = JSON.parse(fs.readFileSync(path.join(root, '.github/hooks/hooks.json'), 'utf8'));
  const entry = cfg.hooks.PreToolUse.find(e => e.hooks.some(h => h.command.includes('gate-approval.mjs')));
  assert.ok(entry, 'no PreToolUse entry runs gate-approval.mjs');
  const matcher = new RegExp(`^(?:${entry.matcher})$`);
  for (const tool of ['Bash', 'PowerShell', 'mcp__github__merge_pull_request']) assert.ok(matcher.test(tool), tool);
  assert.ok(!matcher.test('Read'));
  assert.match(entry.hooks[0].command, /\$\{CLAUDE_PLUGIN_ROOT\}/);
});
