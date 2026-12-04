#!/usr/bin/env node
// Approval hook (Claude Code PreToolUse), shipped with the agentic-sdlc plugin.
// A local agent may file, comment and read freely, but it asks a person before it
// opens a gate: adding or removing status:ready, route:* or risk:*, removing hold,
// closing an issue, or merging a pull request. Those are a person's decisions in the
// factory; status:ready with route:agent starts Copilot.
//
// It reads the commands an agent runs (Bash, PowerShell) and GitHub MCP tool calls.
// It cannot see inside a script the agent runs (python file.py that calls gh), so it
// narrows what an agent does by habit; it is not a security boundary.
// Tests: node --test scripts/tests/gate-approval.test.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const isGate = label => /^(status:ready|route:.+|risk:.+)$/i.test(label);
const isGateOrHold = label => isGate(label) || /^hold$/i.test(label);
const isGh = token => /(^|[\\/])gh(\.exe)?$/i.test(token);

function ask(what) {
  return {
    permissionDecision: 'ask',
    permissionDecisionReason: `Factory gate: ${what}. In the factory this is a person's decision, so a person approves it here.`,
  };
}

function labelChange(added, removed) {
  const parts = [];
  const add = added.filter(isGate);
  const remove = removed.filter(isGateOrHold);
  if (add.length) parts.push(`adds ${add.join(', ')}`);
  if (remove.length) parts.push(`removes ${remove.join(', ')}`);
  return parts.length ? ask(`this ${parts.join(' and ')}`) : null;
}

// Hide what an agent writes as text (quoted strings, heredoc bodies) so that a merge
// command quoted in an issue body is not taken for a merge. Each quoted string becomes
// a placeholder; unmask() gives its text back where a flag's value is needed.
function mask(command) {
  const quoted = [];
  let text = command.replace(
    /(<<-?\s*(['"]?)(\w+)\2)([^\n]*\n)[\s\S]*?\n[ \t]*\3[ \t]*(?=\n|$)/g,
    (_, start, _q, _tag, rest) => `${start}${rest}`,
  );
  text = text.replace(/"(?:\\.|[^"\\])*"|'[^']*'/g, m => {
    quoted.push(m.slice(1, -1));
    return `\u0000${quoted.length - 1}\u0000`;
  });
  const unmask = s => s.replace(/\u0000(\d+)\u0000/g, (_, i) => quoted[Number(i)]);
  return { text, unmask };
}

function fromGh(args, unmask) {
  // gh takes -R/--repo before the command too: gh -R o/r pr merge 38.
  while (/^(-R|--repo)(=.*)?$/.test(args[0] ?? '')) args = args.slice(/=/.test(args[0]) ? 1 : 2);
  const [group, action] = args;
  if (group === 'pr' && action === 'merge') return ask('this merges a pull request');
  if (group === 'issue' && action === 'close') return ask('this closes an issue');
  if ((group === 'issue' || group === 'pr') && (action === 'edit' || action === 'create')) {
    const added = [];
    const removed = [];
    for (let i = 2; i < args.length; i++) {
      const m = /^(--add-label|--remove-label|--label|-l)(?:=(.*))?$/.exec(args[i]);
      if (!m) continue;
      const value = unmask(m[2] ?? args[++i] ?? '');
      const labels = value.split(',').map(s => s.trim()).filter(Boolean);
      (m[1] === '--remove-label' ? removed : added).push(...labels);
    }
    return labelChange(added, removed);
  }
  if (group === 'api') return fromApi(args.slice(1), unmask);
  return null;
}

function fromApi(args, unmask) {
  const text = args.map(unmask).join(' ');
  let method = '';
  const fields = [];
  let target = '';
  let input = false;
  for (let i = 0; i < args.length; i++) {
    const a = args[i];
    const flag = /^(-X|--method|-f|--raw-field|-F|--field|--input|-H|--header|-q|--jq|-t|--template|--hostname|--cache)(?:=(.*))?$/.exec(a);
    if (flag) {
      const value = unmask(flag[2] ?? args[++i] ?? '');
      if (flag[1] === '-X' || flag[1] === '--method') method = value.toUpperCase();
      else if (/^(-f|--raw-field|-F|--field)$/.test(flag[1])) fields.push(value);
      else if (flag[1] === '--input') input = true;
      continue;
    }
    if (!a.startsWith('-') && !target) target = unmask(a).replace(/^\/+/, '');
  }
  if (!method) method = fields.length || input ? 'POST' : 'GET';

  if (target === 'graphql') {
    const m = /mutation[\s\S]*?\b(mergePullRequest|enablePullRequestAutoMerge|addLabelsToLabelable|removeLabelsFromLabelable|closeIssue)\b/.exec(text);
    return m ? ask(`this runs the GraphQL mutation ${m[1]}`) : null;
  }
  if (/\/pulls\/\d+\/merge$/.test(target) && method !== 'GET') return ask('this merges a pull request');

  const labelsPath = /\/issues\/\d+\/labels(?:\/([^/?\s]+))?$/.exec(target);
  if (labelsPath && method !== 'GET') {
    if (labelsPath[1] && method === 'DELETE') return labelChange([], [decodeURIComponent(labelsPath[1])]);
    if (input) return ask('this sets labels from a file the hook cannot read');
    const labels = fields.map(f => /^labels(?:\[\])?=(.*)$/.exec(f)?.[1]).filter(Boolean);
    return method === 'DELETE' ? labelChange([], labels) : labelChange(labels, []);
  }

  if (/\/issues\/\d+$/.test(target) && method !== 'GET') {
    if (fields.some(f => /^state=closed$/i.test(f))) return ask('this closes an issue');
    if (input) return ask('this updates an issue from a file the hook cannot read');
    const labels = fields.map(f => /^labels(?:\[\])?=(.*)$/.exec(f)?.[1]).filter(Boolean);
    return labelChange(labels, []);
  }
  return null;
}

function fromCommand(command) {
  const { text, unmask } = mask(command);
  for (const segment of text.split(/&&|\|\||[;|&\n]/)) {
    const tokens = segment.trim().split(/\s+/).filter(Boolean);
    const at = tokens.findIndex(t => isGh(unmask(t)));
    if (at < 0) continue;
    const d = fromGh(tokens.slice(at + 1), unmask);
    if (d) return d;
  }
  return null;
}

function fromMcp(tool, input) {
  if (/merge_pull_request|merge_pr/i.test(tool)) return ask('this merges a pull request');
  if (String(input.state ?? '').toLowerCase() === 'closed' && /issue/i.test(tool)) return ask('this closes an issue');
  const labels = Array.isArray(input.labels) ? input.labels.map(l => (typeof l === 'string' ? l : l?.name ?? '')) : [];
  if (/remove.*label/i.test(tool)) return labelChange([], [...labels, input.label ?? input.name ?? ''].filter(Boolean));
  return labelChange(labels, []);
}

export function decide(toolName, toolInput) {
  const name = String(toolName ?? '');
  if (name === 'Bash' || name === 'PowerShell') return fromCommand(String(toolInput?.command ?? ''));
  if (name.startsWith('mcp__')) return fromMcp(name, toolInput ?? {});
  return null;
}

function main() {
  let event;
  try {
    event = JSON.parse(fs.readFileSync(0, 'utf8'));
  } catch {
    process.exit(0); // never block every tool call because the input was unreadable
  }
  const d = decide(event.tool_name, event.tool_input);
  if (d) process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: 'PreToolUse', ...d } }));
  process.exit(0);
}

const self = fileURLToPath(import.meta.url);
const ran = process.argv[1] ? path.resolve(process.argv[1]) : '';
if (process.platform === 'win32' ? self.toLowerCase() === ran.toLowerCase() : self === ran) main();
