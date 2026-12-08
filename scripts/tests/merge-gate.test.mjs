// Tests the merge gate's decision in .github/workflows/factory-merge-gate.yml: takes
// the github-script of "Decide each pull request's tier" out of the YAML, runs it
// against a mocked GitHub, and checks who merges each pull request and why.
// The gate is the one part of the factory that merges without a person.
// Run with: node scripts/tests/merge-gate.test.mjs
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const require = createRequire(import.meta.url);

function decideScript() {
  const lines = fs.readFileSync(path.join(root, '.github/workflows/factory-merge-gate.yml'), 'utf8').split('\n');
  const step = lines.findIndex(l => l.includes("name: Decide each pull request's tier"));
  if (step < 0) throw new Error('the decide step is gone from factory-merge-gate.yml');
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
const run = new AsyncFunction('require', 'github', 'context', 'core', decideScript());

const REVIEWER = 'agentic-sdlc-reviewer';
const HEAD = 'a'.repeat(40);
const OLD = 'b'.repeat(40);
const STABLE = 'c'.repeat(40);
const ago = minutes => new Date(Date.now() - minutes * 60000).toISOString();
const verdict = (v, sha, round) => `**Factory review**\n<!-- review-pr:verdict=${v} sha=${sha} round=${round} -->`;
const POLICY = { mode: 'auto', max_changed_lines: 400, require_human_paths: ['docs/architecture/**'], hold_minutes: 30,
  hold_notify: ['viktoria-loe'], stall_hours: 2, copilot_fix_timeout_hours: 24 };

// One pull request that is ready to merge but for the hold: a low-risk ticket, green
// checks, a passing review of the head commit, no open thread, a README change.
// `o` overrides any part.
function pullRequest(o = {}) {
  const number = o.number ?? 7;
  return {
    pr: { number, draft: false, head: { ref: 'copilot/fix', sha: HEAD }, labels: (o.labels ?? []).map(name => ({ name })),
      body: '## Goals\n\n<!-- factory-notes:start -->\n<!-- factory-notes:end -->', created_at: ago(60), updated_at: o.updatedAt ?? ago(40),
      ...o.pr },
    files: o.files ?? [{ filename: 'README.md', additions: 3, deletions: 1 }],
    data: {
      closingIssuesReferences: { nodes: (o.tickets ?? [{ number: 5, labels: ['risk:low'] }]).map(t => ({ number: t.number, labels: { nodes: t.labels.map(name => ({ name })) } })) },
      commits: { nodes: [{ commit: { oid: HEAD, statusCheckRollup: { state: o.checks ?? 'SUCCESS', contexts: { pageInfo: { hasNextPage: false }, nodes: o.contexts ?? [] } }, checkSuites: { nodes: [{ createdAt: o.pushedAt ?? ago(40) }] } } }] },
      timelineItems: { nodes: [{ createdAt: o.readyAt ?? ago(40) }] },
      reviews: { nodes: o.reviews ?? [{ author: { login: REVIEWER }, body: verdict('pass', HEAD, 1), submittedAt: ago(35), commit: { oid: HEAD } }] },
      reviewThreads: { nodes: o.threads ?? [] },
      comments: { nodes: o.comments ?? [] },
    },
    release: o.release, tree: o.tree,
  };
}
// One check run on the head commit, as statusCheckRollup.contexts lists it; a higher id is a later run.
const checkRun = (id, name, conclusion, workflow = 'PR shape') => ({ __typename: 'CheckRun', databaseId: id, name,
  status: conclusion ? 'COMPLETED' : 'IN_PROGRESS', conclusion, checkSuite: { workflowRun: { workflow: { name: workflow } } } });
const holdNotice = minutesAgo => ({ body: `@viktoria-loe: the factory will merge this.\n\n<!-- merge-gate:hold-notice sha=${HEAD} -->`, createdAt: ago(minutesAgo) });

async function gate(cases, { policy = POLICY, factorySkills = { factory: 'viktoria-loe/Agentic-SDLC', stable: '', skills: {} } } = {}) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'merge-gate-'));
  fs.writeFileSync(path.join(dir, 'policy.json'), JSON.stringify(policy));
  fs.writeFileSync(path.join(dir, 'factory-skills.json'), JSON.stringify(factorySkills));
  const byNumber = new Map(cases.map(c => [c.pr.number, c]));
  const out = { outputs: {}, comments: [], labels: [], removed: [], bodies: {} };
  const github = {
    rest: {
      pulls: { list: 'list', listFiles: 'listFiles', update: async ({ pull_number, body }) => { out.bodies[pull_number] = body; } },
      issues: {
        createComment: async ({ issue_number, body }) => out.comments.push({ number: issue_number, body }),
        addLabels: async ({ issue_number, labels }) => out.labels.push({ number: issue_number, labels }),
        removeLabel: async ({ issue_number, name }) => out.removed.push({ number: issue_number, name }),
      },
      repos: { getContent: async ({ issue_number, ref }) => {
        const c = cases.find(x => x.pr.head.sha === ref);
        if (!c?.release) throw new Error('404');
        return { data: { content: Buffer.from(c.release + '\n').toString('base64') } };
      } },
      git: { getTree: async ({ tree_sha }) => ({ data: { truncated: false, tree: cases.find(x => x.pr.head.sha === tree_sha).tree } }) },
    },
    paginate: async (fn, params) => fn === 'list' ? cases.map(c => c.pr) : byNumber.get(params.pull_number).files,
    graphql: async (q, { n }) => ({ repository: { pullRequest: byNumber.get(n).data } }),
  };
  const core = { info: () => {}, setOutput: (k, v) => { out.outputs[k] = v; } };
  process.env.REVIEWER = REVIEWER;
  const cwd = process.cwd();
  process.chdir(dir);
  try { await run(require, github, { repo: { owner: 'o', repo: 'r' } }, core); }
  finally { process.chdir(cwd); fs.rmSync(dir, { recursive: true, force: true }); }
  out.merge = JSON.parse(out.outputs.merge ?? '[]');
  out.wakes = JSON.parse(out.outputs.wakes ?? '[]');
  out.note = n => (out.bodies[n] ?? '').split('<!-- factory-notes:start -->')[1]?.split('<!-- factory-notes:end -->')[0] ?? '';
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
// Tier 1: a person merges, with this reason.
async function personMerges(o, reason, options) {
  const g = await gate([pullRequest(o)], options);
  expect(g.merge, [], 'merged');
  has(g.note(7), 'a person merges this', 'note');
  has(g.note(7), reason, 'reason');
  expect(g.labels, [{ number: 7, labels: ['merge:person'] }], 'merge:person label');
  return g;
}

// --- Tier 0: the factory merges ----------------------------------------------------

await test('everything done and the hold over: the factory merges it, at the head commit, with its ticket', async () => {
  const g = await gate([pullRequest({ comments: [holdNotice(31)] })]);
  expect(g.merge, [{ number: 7, sha: HEAD, tickets: [5] }], 'merge');
  has(g.note(7), 'tier 0, ready', 'note');
  expect(g.comments, [], 'no second notice');
});

await test('everything done but no notice yet: it posts one notice, naming hold_notify, and wakes the gate as the hold ends', async () => {
  const g = await gate([pullRequest()]);
  expect(g.merge, [], 'merged during the hold');
  expect(g.comments.length, 1, 'notices');
  has(g.comments[0].body, '@viktoria-loe', 'mention');
  has(g.comments[0].body, `<!-- merge-gate:hold-notice sha=${HEAD} -->`, 'marker');
  has(g.note(7), 'the hold, until', 'note');
  if (g.wakes.length !== 1 || g.wakes[0].seconds < 30 * 60 || g.wakes[0].seconds > 32 * 60) throw new Error(`wake: ${JSON.stringify(g.wakes)}`);
});

await test('the hold has not run out yet: it waits, and posts nothing new', async () => {
  const g = await gate([pullRequest({ comments: [holdNotice(10)] })]);
  expect(g.merge, [], 'merged');
  expect(g.comments, [], 'comments');
  has(g.note(7), 'the hold, until', 'note');
});

await test('a skills sync that is exactly stable merges without a ticket or a review', async () => {
  const sync = pullRequest({ pr: { head: { ref: 'factory/skills-sync', sha: HEAD } }, tickets: [], reviews: [], comments: [holdNotice(31)],
    files: [{ filename: '.github/skills/review-pr/SKILL.md', additions: 2, deletions: 1 }, { filename: '.github/skills/SKILLS_RELEASE', additions: 1, deletions: 1 }],
    release: STABLE, tree: [{ type: 'blob', path: '.github/skills/review-pr/SKILL.md', sha: 's1' }, { type: 'blob', path: '.github/skills/SKILLS_RELEASE', sha: 'r' }] });
  const g = await gate([sync], { factorySkills: { factory: 'viktoria-loe/Agentic-SDLC', stable: STABLE, skills: { 'review-pr/SKILL.md': 's1' } } });
  expect(g.merge.map(m => m.number), [7], 'merge');
});

// --- Tier 1: a person merges --------------------------------------------------------

await test('a factory file needs a person', async () => {
  await personMerges({ files: [{ filename: '.github/workflows/review.yml', additions: 1, deletions: 0 }] }, 'factory file `.github/workflows/review.yml`');
  await personMerges({ files: [{ filename: 'AGENTS.md', additions: 1, deletions: 0 }] }, 'factory file `AGENTS.md`');
});

await test("a path the merge policy reserves needs a person", async () => {
  await personMerges({ files: [{ filename: 'docs/architecture/0001-stack.md', additions: 9, deletions: 0 }] }, 'path needs a person: `docs/architecture/0001-stack.md`');
});

await test('no linked ticket, a ticket that is not low risk, or a spike needs a person', async () => {
  await personMerges({ tickets: [] }, 'no linked ticket');
  await personMerges({ tickets: [{ number: 5, labels: ['risk:medium'] }] }, '#5 is not low risk');
  await personMerges({ tickets: [{ number: 5, labels: ['risk:low', 'type:spike'] }] }, '#5 is a spike: spikes never merge');
});

await test('more changed lines than max_changed_lines needs a person', async () => {
  await personMerges({ files: [{ filename: 'src/a.ts', additions: 300, deletions: 101 }] }, '401 changed lines, over 400');
});

await test('the hold label stops the merge, even with the hold over', async () => {
  await personMerges({ labels: ['hold'], comments: [holdNotice(31)] }, 'a person added the hold label');
});

await test('three fix rounds with changes still needed need a person', async () => {
  await personMerges({ reviews: [{ author: { login: REVIEWER }, body: verdict('changes-needed', HEAD, 4), submittedAt: ago(35), commit: { oid: HEAD } }] }, 'three review fix rounds used');
});

await test('Copilot asked to fix this commit over copilot_fix_timeout_hours ago needs a person', async () => {
  await personMerges({ comments: [{ body: `@copilot please fix\n<!-- review-pr:asked sha=${HEAD} round=2 -->`, createdAt: ago(25 * 60) }] }, 'has not pushed');
});

await test('failing checks with nothing new for stall_hours need a person', async () => {
  await personMerges({ checks: 'FAILURE', pushedAt: ago(3 * 60), readyAt: ago(3 * 60),
    reviews: [{ author: { login: REVIEWER }, body: verdict('pass', HEAD, 1), submittedAt: ago(3 * 60), commit: { oid: HEAD } }] }, 'checks are FAILURE, with nothing new for over 2 hours');
});

await test('a skills sync that differs from stable, or changes anything else, needs a person', async () => {
  const base = { pr: { head: { ref: 'factory/skills-sync', sha: HEAD } }, tickets: [], reviews: [], release: STABLE };
  const skills = { factory: 'viktoria-loe/Agentic-SDLC', stable: STABLE, skills: { 'review-pr/SKILL.md': 's1' } };
  await personMerges({ ...base, files: [{ filename: '.github/skills/review-pr/SKILL.md', additions: 1, deletions: 0 }],
    tree: [{ type: 'blob', path: '.github/skills/review-pr/SKILL.md', sha: 'tampered' }] }, '.github/skills/ differs from stable', { factorySkills: skills });
  await personMerges({ ...base, files: [{ filename: '.github/skills/review-pr/SKILL.md', additions: 1, deletions: 0 }, { filename: 'README.md', additions: 1, deletions: 0 }],
    tree: [{ type: 'blob', path: '.github/skills/review-pr/SKILL.md', sha: 's1' }] }, 'it also changes `README.md`', { factorySkills: skills });
  await personMerges({ ...base, release: OLD, files: [{ filename: '.github/skills/review-pr/SKILL.md', additions: 1, deletions: 0 }],
    tree: [{ type: 'blob', path: '.github/skills/review-pr/SKILL.md', sha: 's1' }] }, `SKILLS_RELEASE is ${OLD.slice(0, 7)}`, { factorySkills: skills });
});

// --- Waiting: tier 0, not yet ------------------------------------------------------

await test('a pass from anyone but the reviewer App does not count', async () => {
  const g = await gate([pullRequest({ comments: [holdNotice(31)], reviews: [{ author: { login: 'someone' }, body: verdict('pass', HEAD, 1), submittedAt: ago(35), commit: { oid: HEAD } }] })]);
  expect(g.merge, [], 'merged');
  has(g.note(7), 'no review yet', 'note');
});

await test('a pass of an older commit does not count', async () => {
  const g = await gate([pullRequest({ comments: [holdNotice(31)], reviews: [{ author: { login: REVIEWER }, body: verdict('pass', OLD, 1), submittedAt: ago(35), commit: { oid: OLD } }] })]);
  expect(g.merge, [], 'merged');
  has(g.note(7), 'the reviewer has not reviewed the latest commit', 'note');
});

await test('changes needed, or an open thread, waits', async () => {
  let g = await gate([pullRequest({ reviews: [{ author: { login: REVIEWER }, body: verdict('changes-needed', HEAD, 1), submittedAt: ago(35), commit: { oid: HEAD } }] })]);
  has(g.note(7), 'the review needs changes (round 1)', 'changes needed');
  g = await gate([pullRequest({ comments: [holdNotice(31)], threads: [{ isResolved: false }, { isResolved: true }] })]);
  expect(g.merge, [], 'merged with an open thread');
  has(g.note(7), '1 unresolved review thread(s)', 'thread');
});

await test('checks still running: it waits and wakes the gate in five minutes', async () => {
  const g = await gate([pullRequest({ checks: 'PENDING' })]);
  expect(g.merge, [], 'merged');
  has(g.note(7), 'checks are PENDING', 'note');
  expect(g.wakes, [{ pr: 7, seconds: 300 }], 'wakes');
  expect(g.comments, [], 'no hold notice while checks run');
});

// ai-bids #64: a push and a body edit started pr-shape twice, the first run was cancelled,
// and GitHub's rollup said FAILURE with every check green.
await test('a cancelled run that a later run of the same check replaced does not count: it merges', async () => {
  const g = await gate([pullRequest({ comments: [holdNotice(31)], checks: 'FAILURE', contexts: [
    checkRun(1, 'pr-shape', 'CANCELLED'), checkRun(2, 'pr-shape', 'SUCCESS'), checkRun(3, 'test', 'SUCCESS', 'Test')] })]);
  expect(g.merge, [{ number: 7, sha: HEAD, tickets: [5] }], 'merge');
});

await test('a check whose newest run was cancelled or failed still keeps it waiting, whatever ran before', async () => {
  for (const contexts of [
    [checkRun(1, 'pr-shape', 'CANCELLED'), checkRun(3, 'test', 'SUCCESS', 'Test')],
    [checkRun(1, 'pr-shape', 'SUCCESS'), checkRun(2, 'pr-shape', 'FAILURE')],
    [checkRun(1, 'test', 'CANCELLED', 'Test'), checkRun(2, 'test', 'SUCCESS', 'Other')],
    [checkRun(1, 'pr-shape', 'SUCCESS'), { __typename: 'StatusContext', context: 'ci/legacy', state: 'ERROR' }],
  ]) {
    const g = await gate([pullRequest({ comments: [holdNotice(31)], checks: 'FAILURE', contexts })]);
    expect(g.merge, [], `merged with ${JSON.stringify(contexts.map(c => c.name ?? c.context))}`);
    has(g.note(7), 'checks are FAILURE', 'note');
  }
});

await test('a cancelled run replaced by one still running: it waits on PENDING checks', async () => {
  const g = await gate([pullRequest({ checks: 'FAILURE', contexts: [checkRun(1, 'pr-shape', 'CANCELLED'), checkRun(2, 'pr-shape', null)] })]);
  expect(g.merge, [], 'merged');
  has(g.note(7), 'checks are PENDING', 'note');
});

// --- Modes and drafts -----------------------------------------------------------------

await test('suggest mode merges nothing and posts no notice, but says what it would do', async () => {
  const g = await gate([pullRequest({ comments: [holdNotice(31)] })], { policy: { ...POLICY, mode: 'suggest' } });
  expect(g.merge, [], 'merged');
  has(g.note(7), 'In auto mode the factory would merge it now.', 'note');
});

await test('off mode does nothing at all', async () => {
  const g = await gate([pullRequest({ comments: [holdNotice(31)] })], { policy: { ...POLICY, mode: 'off' } });
  expect([g.merge, g.comments, g.labels, Object.keys(g.bodies)], [[], [], [], []], 'actions');
});

await test("a stalled Copilot draft goes to a person once; a person's own draft is left alone", async () => {
  const copilot = pullRequest({ number: 8, updatedAt: ago(3 * 60), pr: { draft: true, head: { ref: 'copilot/x', sha: HEAD } } });
  const mine = pullRequest({ number: 9, updatedAt: ago(3 * 60), pr: { draft: true, head: { ref: 'feature/x', sha: HEAD } } });
  let g = await gate([copilot, mine]);
  expect(g.labels, [{ number: 8, labels: ['needs-person'] }], 'labels');
  expect(g.comments.map(c => c.number), [8], 'comments');
  g = await gate([pullRequest({ number: 8, updatedAt: ago(3 * 60), labels: ['needs-person'], pr: { draft: true, head: { ref: 'copilot/x', sha: HEAD } } })]);
  expect([g.labels, g.comments], [[], []], 'a second run');
});

await test('a tier 0 pull request loses a merge:person label it no longer needs', async () => {
  const g = await gate([pullRequest({ labels: ['merge:person'] })]);
  expect(g.removed, [{ number: 7, name: 'merge:person' }], 'removed');
});

// needs-person stops review follow-up's fix rounds, so the gate never adds it for
// tier 1 (viktoria-loe/ai-bids-agentic-sdlc#59) and never removes a person's.
await test('tier 1 adds merge:person, not needs-person, and keeps a needs-person already there', async () => {
  const g = await gate([pullRequest({ labels: ['needs-person'], tickets: [{ number: 5, labels: ['risk:medium'] }] })]);
  expect([g.labels, g.removed], [[{ number: 7, labels: ['merge:person'] }], []], 'labels added and removed');
});

await test("a tier 0 pull request keeps a person's needs-person, and loses the gate's own stalled-draft one", async () => {
  let g = await gate([pullRequest({ labels: ['needs-person'] })]);
  expect(g.removed, [], 'removed when a person added it');
  g = await gate([pullRequest({ labels: ['needs-person'], comments: [{ body: 'stalled\n\n<!-- merge-gate:stalled-draft -->', createdAt: ago(200) }] })]);
  expect(g.removed, [{ number: 7, name: 'needs-person' }], 'removed after a stalled draft');
  g = await gate([pullRequest({ labels: ['needs-person'], tickets: [{ number: 5, labels: ['risk:medium'] }],
    comments: [{ body: '<!-- merge-gate:stalled-draft -->', createdAt: ago(200) }] })]);
  expect(g.removed, [], 'removed at tier 1');
});

// The reviewer adds needs-person when the fix rounds run out, and mark-ready when Copilot
// changes .github/. Both make the pull request tier 1, so a stalled-draft comment from
// earlier never lets the gate remove that needs-person.
await test('a needs-person added after a stalled draft, when fix rounds run out or Copilot changes .github/, stays', async () => {
  const stalled = { body: 'stalled\n\n<!-- merge-gate:stalled-draft -->', createdAt: ago(300) };
  for (const [why, o] of [
    ['three fix rounds used', { reviews: [{ author: { login: REVIEWER }, body: verdict('changes-needed', HEAD, 4), submittedAt: ago(35), commit: { oid: HEAD } }] }],
    ['a factory file', { files: [{ filename: '.github/workflows/review.yml', additions: 1, deletions: 0 }] }],
  ]) {
    const g = await gate([pullRequest({ labels: ['needs-person'], comments: [stalled], ...o })]);
    expect([g.labels, g.removed], [[{ number: 7, labels: ['merge:person'] }], []], `${why}: labels added and removed`);
  }
});

if (failed) { console.log(`${failed} failed`); process.exit(1); }
