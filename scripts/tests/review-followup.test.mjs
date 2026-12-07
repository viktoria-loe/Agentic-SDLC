// Tests review follow-up's decision in .github/workflows/factory-review-followup.yml:
// takes the github-script of "Ask Copilot when the review needs changes" out of the
// YAML, runs it against a mocked GitHub, and checks whether Copilot is asked for a
// fix round. The labels matter most: the merge gate's merge:person must not stop it,
// needs-person and hold must.
// Run with: node scripts/tests/review-followup.test.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');

function askScript() {
  const lines = fs.readFileSync(path.join(root, '.github/workflows/factory-review-followup.yml'), 'utf8').split('\n');
  const step = lines.findIndex(l => l.includes('name: Ask Copilot when the review needs changes'));
  if (step < 0) throw new Error('the ask step is gone from factory-review-followup.yml');
  const start = lines.findIndex((l, i) => i > step && /^\s+script: \|\s*$/.test(l)) + 1;
  const indent = lines[start].match(/^ */)[0].length;
  const body = [];
  for (const l of lines.slice(start)) {
    if (l.trim() && l.match(/^ */)[0].length < indent) break;
    body.push(l.slice(indent));
  }
  return body.join('\n');
}
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
const run = new AsyncFunction('github', 'context', 'core', askScript());

const REVIEWER = 'agentic-sdlc-reviewer';
const HEAD = 'a'.repeat(40);
const verdict = (v, sha, round) => `**Factory review**\n<!-- review-pr:verdict=${v} sha=${sha} round=${round} -->`;

// A ready Copilot pull request whose review of the head commit says changes-needed,
// round 1, with one open thread from the reviewer. `o` overrides any part.
function pullRequest(o = {}) {
  return {
    pr: { number: 7, draft: false, head: { ref: 'copilot/fix', sha: HEAD }, labels: (o.labels ?? []).map(name => ({ name })),
      assignees: o.assignees ?? [{ login: 'Copilot' }], ...o.pr },
    data: {
      reviews: { nodes: o.reviews ?? [{ author: { login: REVIEWER }, body: verdict('changes-needed', HEAD, 1), commit: { oid: HEAD } }] },
      reviewThreads: { nodes: [{ isResolved: false, path: 'src/a.js', line: 3,
        comments: { nodes: [{ author: { login: REVIEWER }, body: 'Blocking: the error is swallowed.', url: 'u1' }] } }] },
      comments: { nodes: o.comments ?? [] },
    },
  };
}

async function followup(c) {
  const out = { comments: [], outputs: {}, info: [] };
  const github = {
    rest: {
      pulls: { list: async () => ({ data: [c.pr] }) },
      issues: { createComment: async ({ issue_number, body }) => out.comments.push({ number: issue_number, body }) },
    },
    graphql: async () => ({ repository: { pullRequest: c.data } }),
  };
  const core = { info: m => out.info.push(m), setOutput: (k, v) => { out.outputs[k] = v; } };
  process.env.HEAD_SHA = HEAD;
  process.env.BRANCH = c.pr.head.ref;
  process.env.REVIEWER = REVIEWER;
  await run(github, { repo: { owner: 'o', repo: 'r' } }, core);
  out.asked = out.outputs.asked === 'true';
  return out;
}

let failed = 0;
async function test(name, fn) {
  try { await fn(); console.log(`PASS ${name}`); }
  catch (e) { failed++; console.log(`FAIL ${name}: ${e.message}`); }
}
function expect(actual, wanted, what) {
  const a = JSON.stringify(actual), w = JSON.stringify(wanted);
  if (a !== w) throw new Error(`${what}: got ${a}, wanted ${w}`);
}

await test('a changes-needed review gets a fix round that lists the open thread', async () => {
  const f = await followup(pullRequest());
  expect(f.asked, true, 'asked');
  expect(f.comments.length, 1, 'comments');
  if (!f.comments[0].body.includes('@copilot') || !f.comments[0].body.includes('`src/a.js:3`')) throw new Error(`comment: ${f.comments[0].body}`);
});

// ai-bids #63: Copilot stopped a fix round on one long line it never tried to fix.
await test('the fix round says a failing lint or format check is not a reason to stop', async () => {
  const f = await followup(pullRequest());
  if (!f.comments[0]?.body.includes('A failing lint or format check is not a reason to stop: fix it and push.')) throw new Error(`comment: ${f.comments[0]?.body}`);
});

// viktoria-loe/ai-bids-agentic-sdlc#59: the merge gate labelled a tier 1 pull request
// seconds after it was marked ready, the review then needed changes, and follow-up
// skipped it for that label. Read the label from the gate itself, so the two files
// cannot drift apart again.
function tierOneLabel() {
  const gate = fs.readFileSync(path.join(root, '.github/workflows/factory-merge-gate.yml'), 'utf8');
  const line = gate.split('\n').find(l => l.includes('tier === 1') && l.includes('addLabels'));
  const label = line?.match(/labels: \['([^']+)'\]/)?.[1];
  if (!label) throw new Error('no tier 1 addLabels line in factory-merge-gate.yml');
  return label;
}

await test('a tier 1 pull request still gets a fix round: the label the merge gate adds does not stop it', async () => {
  const label = tierOneLabel();
  const f = await followup(pullRequest({ labels: [label] }));
  expect(f.asked, true, `asked with the gate's ${label} label (${f.info.join(' ')})`);
});

for (const label of ['needs-person', 'hold']) {
  await test(`${label} stops the fix rounds`, async () => {
    const f = await followup(pullRequest({ labels: ['merge:person', label] }));
    expect([f.asked, f.comments.length], [false, 0], 'asked');
    expect(f.info, [`Not asking Copilot: it has the ${label} label.`], 'reason');
  });
}

await test('no fix round once three are used, for a draft, or when Copilot is unassigned', async () => {
  for (const o of [
    { reviews: [{ author: { login: REVIEWER }, body: verdict('changes-needed', HEAD, 4), commit: { oid: HEAD } }] },
    { pr: { draft: true } },
    { assignees: [{ login: 'someone' }] },
  ]) expect((await followup(pullRequest(o))).asked, false, JSON.stringify(o));
});

await test('asks once per commit', async () => {
  const f = await followup(pullRequest({ comments: [{ body: `<!-- review-pr:asked sha=${HEAD} round=1 -->` }] }));
  expect(f.asked, false, 'asked');
});

if (failed) { console.log(`${failed} failed`); process.exit(1); }
