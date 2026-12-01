// Tests the reviewer's publish step in .github/workflows/factory-review.yml: takes the
// github-script out of the YAML, runs it against a mocked GitHub, and checks the
// review it would post. Run with: node scripts/tests/review-publish.test.mjs
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const require = createRequire(import.meta.url);

// The script block under "Post the review, resolve fixed threads and update the status".
function publishScript() {
  const lines = fs.readFileSync(path.join(root, '.github/workflows/factory-review.yml'), 'utf8').split('\n');
  const step = lines.findIndex(l => l.includes('name: Post the review, resolve fixed threads'));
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
const run = new AsyncFunction('require', 'github', 'context', 'core', publishScript());

const HEAD = 'abcdef0123456789abcdef0123456789abcdef01';
const DIFF = [
  'diff --git a/kept.md b/kept.md',
  '--- a/kept.md',
  '+++ b/kept.md',
  '@@ -1,2 +1,3 @@',
  ' one',
  '+two',
  ' three',
  'diff --git a/gone.yml b/gone.yml',
  'deleted file mode 100644',
  '--- a/gone.yml',
  '+++ /dev/null',
  '@@ -1,3 +0,0 @@',
  '-name: gone',
  '-on: push',
  '-jobs: {}',
  '',
].join('\n');

async function publish(findings, { refuseInline = false } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'review-publish-'));
  fs.writeFileSync(path.join(dir, 'review.json'), JSON.stringify({ verdict: 'changes needed', summary: 'Summary.', findings, fixed: [], notes: [] }));
  fs.writeFileSync(path.join(dir, 'open-threads.json'), '[]');
  fs.writeFileSync(path.join(dir, 'round.txt'), '1\n');
  fs.writeFileSync(path.join(dir, 'diff.patch'), DIFF);
  const posted = [];
  const github = {
    rest: {
      pulls: {
        createReview: async r => {
          if (refuseInline && r.comments?.length) throw new Error('Unprocessable Entity: line could not be resolved');
          posted.push(r);
        },
        listReviews: 'listReviews',
        get: async () => ({ data: { body: '' } }),
        update: async () => {},
      },
      issues: { addLabels: async () => {} },
    },
    paginate: async () => [],
    graphql: async () => ({}),
  };
  Object.assign(process.env, { HEAD_SHA: HEAD, PR: '7', REVIEWER: 'agentic-sdlc-reviewer' });
  const cwd = process.cwd();
  process.chdir(dir);
  try { await run(require, github, { repo: { owner: 'o', repo: 'r' } }, { warning: () => {}, info: () => {} }); }
  finally { process.chdir(cwd); fs.rmSync(dir, { recursive: true, force: true }); }
  if (posted.length !== 1) throw new Error(`FAIL expected one review, got ${posted.length}`);
  return posted[0];
}

const finding = (p, line, body) => ({ category: 'scope', path: p, line, body, confirmed_by: 'diff.patch' });
const countsLine = r => r.body.split('\n')[4];
const marker = r => r.body.match(/<!-- review-pr:counts (.*) -->/)[1];
let failed = 0;
async function test(name, fn) {
  try { await fn(); console.log(`PASS ${name}`); }
  catch (e) { failed++; console.log(`FAIL ${name}: ${e.message}`); }
}
function expect(actual, wanted, what) {
  if (actual !== wanted) throw new Error(`${what}: got ${JSON.stringify(actual)}, wanted ${JSON.stringify(wanted)}`);
}

await test('a finding on a changed line is one thread', async () => {
  const r = await publish([finding('kept.md', 2, 'Line two.')]);
  expect(r.comments.length, 1, 'comments');
  expect(r.comments[0].side, 'RIGHT', 'side');
  expect(countsLine(r), '1 new thread', 'header');
  expect(marker(r), 'opened=1 resolved=0 open=1', 'counts marker');
});

await test('a finding on a deleted file is a thread on the deleted lines', async () => {
  const r = await publish([finding('gone.yml', null, 'Still called from elsewhere.')]);
  expect(r.comments.length, 1, 'comments');
  expect(r.comments[0].path, 'gone.yml', 'path');
  expect(r.comments[0].side, 'LEFT', 'side');
  expect(r.comments[0].line, 1, 'line');
  expect(countsLine(r), '1 new thread', 'header');
  expect(marker(r), 'opened=1 resolved=0 open=1', 'counts marker');
});

await test('a finding outside the diff is counted in the body, not as a thread', async () => {
  const r = await publish([finding('kept.md', 2, 'Line two.'), finding('elsewhere.md', 4, 'Not in the diff.')]);
  expect(r.comments.length, 1, 'comments');
  expect(countsLine(r), '1 new thread · 1 finding in the body', 'header');
  expect(marker(r), 'opened=1 resolved=0 open=1', 'counts marker');
  if (!r.body.includes('Not in the diff.')) throw new Error('the unplaced finding is not in the body');
});

await test('when GitHub refuses the inline comments, the header counts them in the body', async () => {
  const r = await publish([finding('kept.md', 2, 'Line two.'), finding('gone.yml', null, 'Deleted.')], { refuseInline: true });
  expect(r.comments, undefined, 'comments');
  expect(countsLine(r), 'no new threads · 2 findings in the body', 'header');
  expect(marker(r), 'opened=0 resolved=0 open=0', 'counts marker');
  if (!r.body.includes('`kept.md:2`') || !r.body.includes('`gone.yml:1`')) throw new Error('the refused findings are not in the body');
});

await test('no findings: a pass with no new threads', async () => {
  const r = await publish([]);
  if (!r.body.startsWith('**Factory review · round 1 · pass**')) throw new Error(`header: ${r.body.split('\n')[0]}`);
  expect(countsLine(r), 'no new threads', 'header');
});

if (failed) { console.log(`${failed} failed`); process.exit(1); }
