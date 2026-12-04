// Tests the "Tell the tickets waiting on it" step in .github/workflows/factory-ticket-closed.yml:
// takes its github-script out of the YAML, runs it against a mocked GitHub, and checks
// which waiting tickets get a comment, what it says, and that no label changes.
// Run with: node scripts/tests/ticket-closed.test.mjs
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const require = createRequire(import.meta.url);

function stepScript(name) {
  const lines = fs.readFileSync(path.join(root, '.github/workflows/factory-ticket-closed.yml'), 'utf8').split('\n');
  const step = lines.findIndex(l => l.includes(`name: ${name}`));
  if (step < 0) throw new Error(`the step "${name}" is gone from factory-ticket-closed.yml`);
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
const run = new AsyncFunction('require', 'github', 'context', 'core', stepScript('Tell the tickets waiting on it'));

// An open issue. `labels` defaults to status:waiting; `comments` are earlier comment bodies.
const issue = (number, body, o = {}) => ({
  number, body, state: o.state ?? 'open', labels: (o.labels ?? ['status:waiting']).map(name => ({ name })),
  comments: o.comments ?? [], pull_request: o.pr ? { url: 'x' } : undefined,
});

// Closes ticket `closed` in a repository holding `issues`, and returns what the step did.
async function close(closed, issues, { stateReason = 'completed' } = {}) {
  const byNumber = new Map(issues.map(i => [i.number, i]));
  const out = { comments: [], labelCalls: [] };
  const labelCall = name => async () => { out.labelCalls.push(name); };
  const github = {
    rest: {
      issues: {
        listForRepo: 'listForRepo',
        listComments: 'listComments',
        get: async ({ issue_number }) => {
          const i = byNumber.get(issue_number);
          if (!i) throw Object.assign(new Error('Not Found'), { status: 404 });
          return { data: { number: i.number, state: i.state } };
        },
        createComment: async ({ issue_number, body }) => out.comments.push({ number: issue_number, body }),
        addLabels: labelCall('addLabels'), removeLabel: labelCall('removeLabel'),
        setLabels: labelCall('setLabels'), update: labelCall('update'),
      },
    },
    paginate: async (fn, params) => {
      if (fn === 'listForRepo') {
        // GitHub filters by state and label; the step must not rely on more than that.
        return issues.filter(i => i.state === params.state && i.labels.some(l => l.name === params.labels))
          .map(({ comments, ...i }) => i);
      }
      if (fn === 'listComments') return byNumber.get(params.issue_number).comments.map(body => ({ body }));
      throw new Error(`unexpected paginate ${fn}`);
    },
  };
  const context = { repo: { owner: 'o', repo: 'r' }, payload: { issue: { number: closed, state: 'closed', state_reason: stateReason, labels: [] } } };
  await run(require, github, context, { info: () => {} });
  out.on = n => out.comments.filter(c => c.number === n).map(c => c.body);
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
function has(text, part, what) { if (!text.includes(part)) throw new Error(`${what}: ${JSON.stringify(part)} not in ${JSON.stringify(text)}`); }
function lacks(text, part, what) { if (text.includes(part)) throw new Error(`${what}: ${JSON.stringify(part)} in ${JSON.stringify(text)}`); }

await test('a waiting ticket whose only blocker closed is told it can move to status:ready', async () => {
  const r = await close(24, [issue(24, 'the blocker', { state: 'closed', labels: [] }), issue(27, '## Notes\n\nBlocked by #24. The Working phase ticket follows this one.')]);
  expect(r.comments.map(c => c.number), [27], 'commented on');
  has(r.on(27)[0], '#24 closed: no open blockers left', 'names the blocker');
  has(r.on(27)[0], 'ask an agent to run triage, or move this to `status:ready`', 'says what a person does next');
  has(r.on(27)[0], '<!-- blocker-closed:24 -->', 'marker');
});

await test('"Blocked by" mid-sentence, in any case, is found', async () => {
  const r = await close(27, [issue(28, 'Built with the skill, Working phase. blocked BY #27. Show the person first.')]);
  expect(r.comments.map(c => c.number), [28], 'commented on');
});

await test('a ticket with another open blocker is told what it still waits on', async () => {
  const r = await close(3, [issue(5, 'the other blocker', { labels: ['status:in-progress'] }), issue(9, 'Blocked by #3 and #5.')]);
  expect(r.comments.map(c => c.number), [9], 'commented on');
  has(r.on(9)[0], 'still waits on #5', 'open blocker named');
  has(r.on(9)[0], 'stays in `status:waiting`', 'stays waiting');
  lacks(r.on(9)[0], 'no open blockers left', 'not unblocked');
});

await test('a list of blockers that are all closed now is ready', async () => {
  const r = await close(3, [issue(5, 'done', { state: 'closed', labels: [] }), issue(9, 'Blocked by #3, #5 & #8.')]);
  has(r.on(9)[0], 'no open blockers left', '#5 closed and #8 missing both count as not open');
});

await test('each closed blocker is told once, even when it is closed again', async () => {
  const r = await close(3, [issue(9, 'Blocked by #3.', { comments: ['#3 was closed. ...\n\n<!-- blocker-closed:3 -->'] })]);
  expect(r.comments, [], 'comments');
});

await test('a note about a different blocker does not stop this one', async () => {
  const r = await close(3, [issue(9, 'Blocked by #3 and #5.', { comments: ['<!-- blocker-closed:5 -->', '<!-- blocker-closed:33 -->'] })]);
  expect(r.comments.map(c => c.number), [9], 'commented on');
});

await test('tickets not in status:waiting, pull requests, and other mentions of #n get nothing', async () => {
  const r = await close(3, [
    issue(10, 'Blocked by #3.', { labels: ['status:ready'] }),
    issue(17, 'Blocked by #3.', { labels: ['status:triage'] }),
    issue(11, 'Blocked by #3.', { labels: ['status:needs-grilling'] }),
    issue(12, 'Blocked by #3.', { pr: true }),
    issue(13, 'Follows #3. See #3 for context. Closes #3.'),
    issue(14, 'Blocked by #33.'),
    issue(15, 'Blocked by #30, #31.'),
    issue(16, null),
  ]);
  expect(r.comments, [], 'comments');
});

await test('a blocker closed as not planned asks the person to check the ticket still makes sense', async () => {
  const r = await close(3, [issue(9, 'Blocked by #3.')], { stateReason: 'not_planned' });
  has(r.on(9)[0], '#3 closed as not planned: no open blockers left', 'reason');
  has(r.on(9)[0], 'still makes sense', 'check');
});

await test('the factory changes no label on a waiting ticket', async () => {
  const r = await close(3, [issue(5, 'open', { labels: [] }), issue(9, 'Blocked by #3.'), issue(10, 'Blocked by #3 and #5.')]);
  expect(r.comments.length, 2, 'both told');
  expect(r.labelCalls, [], 'label calls');
});

if (failed) { console.log(`${failed} failed`); process.exit(1); }
console.log('All passed');
