// Tests the factory sync in .github/scripts/factory-sync.mjs: what it keeps, what it
// copies, and the pull request it describes. The repositories are built from this
// repository's own committed factory files, so the tests follow the real files.
// Run with: node scripts/tests/factory-sync.test.mjs
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const sync = await import(pathToFileURL(path.join(root, '.github/scripts/factory-sync.mjs')).href);
const { planSync, readFactoryFiles, referenceOnlyFiles, isFactoryFile, RELEASE_FILE } = sync;

const git = (dir, ...args) => execFileSync('git', ['-C', dir, ...args], { encoding: 'utf8' }).trim();

// The reference as committed: the factory files at this repository's HEAD.
const REFERENCE = readFactoryFiles(root, 'HEAD');
const REFERENCE_ONLY = referenceOnlyFiles(fs.readFileSync(path.join(root, 'scripts/setup-org.ps1'), 'utf8'));
const SETUP_LINK = 'https://github.com/viktoria-loe/Agentic-SDLC/blob/master/docs/factory/SETUP.md';

// A factory repository as setup-org.ps1 makes it for phoenix: the owner names in the five
// places, the setup guide linked, the reference-only files left out, and a trailing blank
// line on some workflows from the registration commit.
function organisationCopy(reference) {
  const files = new Map(reference);
  const edit = (file, from, to) => {
    const text = files.get(file);
    if (!text?.includes(from)) throw new Error(`${file} no longer contains ${from}; update this test`);
    files.set(file, text.replaceAll(from, to));
  };
  edit('.github/CODEOWNERS', '@viktoria-loe', '@phoenix/factory-owners');
  edit('.github/merge-policy.yml', '  - viktoria-loe\n', '  - phoenix/factory-owners\n');
  edit('.github/merge-policy.yml', 'viktoria-loe/agentic-skills', 'phoenix/agentic-skills');
  edit('.github/workflows/skills-sync.yml', 'viktoria-loe/agentic-skills', 'phoenix/agentic-skills');
  edit('scripts/setup-labels.ps1', '"viktoria-loe/Agentic-SDLC"', '"phoenix/factory-template"');
  edit('docs/factory/README.md', '](SETUP.md)', `](${SETUP_LINK})`);
  for (const file of REFERENCE_ONLY) files.delete(file);
  for (const file of ['.github/workflows/dispatcher.yml', '.github/workflows/skills-sync.yml']) files.set(file, files.get(file) + '\n');
  return files;
}

// The reference after a commit: { path: new text, or null to delete }.
function commit(reference, changes) {
  const files = new Map(reference);
  for (const [file, text] of Object.entries(changes)) {
    if (text === null) files.delete(file); else files.set(file, text);
  }
  return files;
}
const appendLine = (files, file, line) => files.get(file) + line + '\n';
const replaceIn = (files, file, from, to) => {
  if (!files.get(file).includes(from)) throw new Error(`${file} no longer contains ${from}; update this test`);
  return files.get(file).replace(from, to);
};

const ORG = organisationCopy(REFERENCE);
const plan = (ours, theirs, base) => planSync({ ours, theirs, base, referenceOnly: REFERENCE_ONLY });
const written = result => Object.fromEntries(result.changes.map(c => [c.path, c.how]));

let failed = 0;
async function test(name, fn) {
  try { await fn(); console.log(`PASS ${name}`); }
  catch (e) { failed++; console.log(`FAIL ${name}: ${e.message}`); }
}
function expect(actual, wanted, what) {
  const a = JSON.stringify(actual), w = JSON.stringify(wanted);
  if (a !== w) throw new Error(`${what}: got ${a}, wanted ${w}`);
}

await test('the reference-only files are read from setup-org.ps1', async () => {
  expect(REFERENCE_ONLY, ['docs/factory/SETUP.md', 'scripts/setup-org.ps1', 'scripts/tests/setup-org.tests.ps1',
    '.github/scripts/factory-sync.mjs', 'scripts/tests/factory-sync.test.mjs'], 'reference-only files');
});

await test('the factory files are .github/ without skills/, AGENTS.md, CLAUDE.md, docs/factory/ and scripts/', async () => {
  const yes = ['.github/CODEOWNERS', '.github/workflows/review.yml', 'AGENTS.md', 'CLAUDE.md', 'docs/factory/README.md', 'scripts/setup-labels.ps1'];
  const no = ['.github/skills/review-pr/SKILL.md', RELEASE_FILE, 'README.md', 'docs/plans/README.md', 'docs/architecture/README.md', 'src/app.ts'];
  expect(yes.filter(p => !isFactoryFile(p)), [], 'left out');
  expect(no.filter(isFactoryFile), [], 'taken in');
});

await test('a copy with only the expected differences needs nothing', async () => {
  expect(plan(ORG, REFERENCE, REFERENCE).changes, [], 'changes, with a recorded release');
  expect(plan(ORG, REFERENCE, null).changes, [], 'changes, with no recorded release');
});

await test('a real change is copied, and the owner names stay', async () => {
  const theirs = commit(REFERENCE, {
    '.github/workflows/review.yml': appendLine(REFERENCE, '.github/workflows/review.yml', '# a reviewer fix'),
    '.github/workflows/skills-sync.yml': replaceIn(REFERENCE, '.github/workflows/skills-sync.yml', '"17 * * * *"', '"23 * * * *"'),
    '.github/merge-policy.yml': replaceIn(REFERENCE, '.github/merge-policy.yml', 'hold_minutes: 30', 'hold_minutes: 45'),
    '.github/CODEOWNERS': appendLine(REFERENCE, '.github/CODEOWNERS', '/scripts/ @viktoria-loe'),
  });
  for (const base of [REFERENCE, null]) {
    const result = plan(ORG, theirs, base);
    expect(Object.keys(written(result)).sort(), ['.github/CODEOWNERS', '.github/merge-policy.yml',
      '.github/workflows/review.yml', '.github/workflows/skills-sync.yml'], `files written (base ${base ? 'recorded' : 'unknown'})`);
    const text = Object.fromEntries(result.changes.map(c => [c.path, c.text]));
    if (!text['.github/workflows/review.yml'].endsWith('# a reviewer fix\n')) throw new Error('the reviewer fix is missing');
    const skills = text['.github/workflows/skills-sync.yml'];
    if (!skills.includes('"23 * * * *"') || !skills.includes('phoenix/agentic-skills/.github/workflows/sync.yml@stable') || skills.includes('viktoria-loe')) throw new Error(`skills-sync.yml: ${skills}`);
    if (skills.endsWith('\n\n')) throw new Error('kept the blank line on a workflow that changed');
    const policy = text['.github/merge-policy.yml'];
    if (!policy.includes('hold_minutes: 45') || !policy.includes('  - phoenix/factory-owners\n') || !policy.includes('skills_repository: phoenix/agentic-skills') || policy.includes('viktoria-loe')) throw new Error(`merge-policy.yml: ${policy}`);
    const owners = text['.github/CODEOWNERS'];
    if (!owners.includes('/scripts/ @phoenix/factory-owners') || owners.includes('viktoria-loe')) throw new Error(`CODEOWNERS: ${owners}`);
  }
});

await test('a workflow that did not change keeps its blank line', async () => {
  const theirs = commit(REFERENCE, { '.github/workflows/review.yml': appendLine(REFERENCE, '.github/workflows/review.yml', '# fix') });
  const result = plan(ORG, theirs, REFERENCE);
  expect(Object.keys(written(result)), ['.github/workflows/review.yml'], 'files written');
});

await test('a reference-only file is never copied', async () => {
  const theirs = commit(REFERENCE, {
    'docs/factory/SETUP.md': appendLine(REFERENCE, 'docs/factory/SETUP.md', 'A new step.'),
    'scripts/setup-org.ps1': appendLine(REFERENCE, 'scripts/setup-org.ps1', '# more'),
  });
  expect(plan(ORG, theirs, REFERENCE).changes, [], 'changes');
});

await test('files the reference adds or removes are added or removed', async () => {
  const theirs = commit(REFERENCE, { '.github/workflows/new.yml': 'name: New\n', '.github/workflows/ticket-closed.yml': null });
  expect(written(plan(ORG, theirs, REFERENCE)), { '.github/workflows/new.yml': 'added', '.github/workflows/ticket-closed.yml': 'deleted' }, 'changes');
});

await test("the repository's own files under .github/ and scripts/ stay", async () => {
  const ours = commit(ORG, { '.github/workflows/ci.yml': 'name: CI\n', '.github/workflows/copilot-setup-steps.yml': 'name: Setup\n', 'scripts/build.sh': 'make\n' });
  const theirs = commit(REFERENCE, { '.github/workflows/review.yml': appendLine(REFERENCE, '.github/workflows/review.yml', '# fix') });
  expect(Object.keys(written(plan(ours, theirs, REFERENCE))), ['.github/workflows/review.yml'], 'with a recorded release');
  expect(Object.keys(written(plan(ours, theirs, null))), ['.github/workflows/review.yml'], 'with no recorded release');
});

await test("the repository's own changes merge with the reference's", async () => {
  const ours = commit(ORG, { 'AGENTS.md': replaceIn(ORG, 'AGENTS.md', '- Tests: _TODO_', '- Tests: `npm test`') });
  const theirs = commit(REFERENCE, { 'AGENTS.md': replaceIn(REFERENCE, 'AGENTS.md', '- _None yet._', '- Agents forget X; do Y.') });
  const result = plan(ours, theirs, REFERENCE);
  expect(written(result), { 'AGENTS.md': 'merged' }, 'changes');
  const text = result.changes[0].text;
  if (!text.includes('- Tests: `npm test`') || !text.includes('- Agents forget X; do Y.')) throw new Error('lost one side of the merge');
  expect(result.overwritten, [], 'overwritten');
});

await test('a local change the reference has not touched stays', async () => {
  const ours = commit(ORG, { 'AGENTS.md': replaceIn(ORG, 'AGENTS.md', '- Tests: _TODO_', '- Tests: `npm test`') });
  expect(plan(ours, REFERENCE, REFERENCE).changes, [], 'changes');
});

await test('a clash takes the reference and says so', async () => {
  const ours = commit(ORG, { 'AGENTS.md': replaceIn(ORG, 'AGENTS.md', '- _None yet._', '- Ours.') });
  const theirs = commit(REFERENCE, { 'AGENTS.md': replaceIn(REFERENCE, 'AGENTS.md', '- _None yet._', '- Theirs.') });
  const result = plan(ours, theirs, REFERENCE);
  expect(written(result), { 'AGENTS.md': 'overwrote local changes' }, 'changes');
  if (!result.changes[0].text.includes('- Theirs.') || result.changes[0].text.includes('<<<<<<<')) throw new Error('not the reference version');
  expect(result.overwritten, ['AGENTS.md'], 'overwritten');
});

await test('with no recorded release, a local change is copied over and flagged', async () => {
  const ours = commit(ORG, { 'AGENTS.md': replaceIn(ORG, 'AGENTS.md', '- Tests: _TODO_', '- Tests: `npm test`') });
  const result = plan(ours, REFERENCE, null);
  expect(written(result), { 'AGENTS.md': 'copied' }, 'changes');
  expect(result.unrecorded, true, 'unrecorded');
});

// --- The command, on two throwaway git repositories ----------------------------------

function repository(files) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'factory-sync-'));
  git(dir, 'init', '-q', '-b', 'master');
  git(dir, 'config', 'user.name', 'test'); git(dir, 'config', 'user.email', 'test@example.com');
  git(dir, 'config', 'core.autocrlf', 'false');
  writeTree(dir, files);
  return dir;
}
function writeTree(dir, files, message = 'files') {
  for (const [file, text] of files) {
    const full = path.join(dir, file);
    if (text === null) { fs.rmSync(full, { force: true }); continue; }
    fs.mkdirSync(path.dirname(full), { recursive: true });
    fs.writeFileSync(full, text);
  }
  git(dir, 'add', '-A'); git(dir, 'commit', '-q', '-m', message);
  return git(dir, 'rev-parse', 'HEAD');
}
function runSync(reference, target) {
  const body = path.join(target, '..', `${path.basename(target)}-body.md`);
  const out = execFileSync(process.execPath, [path.join(root, '.github/scripts/factory-sync.mjs'),
    '--reference', reference, '--target', target, '--body', body, '--source', 'viktoria-loe/Agentic-SDLC'], { encoding: 'utf8' });
  const text = fs.existsSync(body) ? fs.readFileSync(body, 'utf8') : null;
  fs.rmSync(body, { force: true });
  return { out, body: text };
}

await test('the command writes the changes, records the release and describes them', async () => {
  const withReadme = new Map([...REFERENCE, ['README.md', '# Agentic SDLC\n']]);
  const reference = repository(withReadme);
  const first = git(reference, 'rev-parse', 'HEAD');
  const target = repository(new Map([...ORG, [RELEASE_FILE, first + '\n'], ['README.md', '# ai-bids\n']]));
  try {
    expect(runSync(reference, target).body, null, 'body when current');
    expect(git(target, 'status', '--porcelain'), '', 'target changed when current');

    writeTree(reference, new Map([['docs/factory/SETUP.md', appendLine(REFERENCE, 'docs/factory/SETUP.md', 'Guide only.')]]), 'SETUP.md: a guide change');
    const fix = writeTree(reference, new Map([['.github/workflows/review.yml', appendLine(REFERENCE, '.github/workflows/review.yml', '# fix')],
      ['.github/workflows/ticket-closed.yml', null]]), 'Reviewer: a fix');
    writeTree(reference, new Map([['README.md', '# Agentic SDLC, renamed\n']]), 'README: not a factory file');

    const { out, body } = runSync(reference, target);
    expect(git(target, 'status', '--porcelain').split('\n').map(l => l.trim()).sort(),
      ['D .github/workflows/ticket-closed.yml', 'M .github/workflows/review.yml', `M ${RELEASE_FILE}`].sort(), 'target changes');
    expect(fs.readFileSync(path.join(target, RELEASE_FILE), 'utf8'), fix + '\n', 'recorded release: the last commit to a synced file');
    if (!out.includes(fix.slice(0, 7))) throw new Error(`output: ${out}`);
    for (const want of ['## Goals\n\n- [x] ', '## Evidence', `${fix.slice(0, 7)} Reviewer: a fix`, '`.github/workflows/review.yml`: updated',
      '`.github/workflows/ticket-closed.yml`: deleted', '<!-- factory-notes:start -->', `viktoria-loe/Agentic-SDLC@${fix.slice(0, 7)}`]) {
      if (!body.includes(want)) throw new Error(`body lacks ${JSON.stringify(want)}:\n${body}`);
    }
    for (const unwanted of ['SETUP.md: a guide change', 'README: not a factory file', 'Read this first']) {
      if (body.includes(unwanted)) throw new Error(`body has ${JSON.stringify(unwanted)}`);
    }
    if (fs.readFileSync(path.join(target, 'README.md'), 'utf8') !== '# ai-bids\n') throw new Error('README.md changed');
  }
  finally { fs.rmSync(reference, { recursive: true, force: true }); fs.rmSync(target, { recursive: true, force: true }); }
});

await test('the command, with no recorded release, warns in the body', async () => {
  const reference = repository(REFERENCE);
  const target = repository(commit(ORG, { 'AGENTS.md': replaceIn(ORG, 'AGENTS.md', '- Tests: _TODO_', '- Tests: `npm test`') }));
  try {
    const { body } = runSync(reference, target);
    if (!body?.includes('Read this first') || !body.includes(`no \`${RELEASE_FILE}\``)) throw new Error(`body:\n${body}`);
    if (!body.includes('`AGENTS.md`: copied')) throw new Error(`body:\n${body}`);
  }
  finally { fs.rmSync(reference, { recursive: true, force: true }); fs.rmSync(target, { recursive: true, force: true }); }
});

if (failed) { console.log(`${failed} failed`); process.exit(1); }
