// The factory sync: brings a factory repository's factory files up to the reference
// repository's master. .github/workflows/factory-sync.yml runs this file from the
// reference's checkout, so every factory repository runs the reference's current copy.
// It lives under .github/ so that a change to it, which runs with a token that can
// write workflows, always needs a person to merge. It stays in the reference
// (setup-org.ps1 $ReferenceOnlyFiles); its tests are scripts/tests/factory-sync.test.mjs.
//
// Factory files are .github/ without skills/ (the skills sync owns those), AGENTS.md,
// CLAUDE.md, docs/factory/ and scripts/. For each, it merges three versions: the
// repository's, the reference's at the release the repository last synced to (recorded in
// .github/FACTORY_RELEASE), and the reference's now. So it brings the reference's changes
// and keeps the repository's own:
//   - the owner names and the setup guide link (LOCAL_VALUES), written into the
//     reference's versions before comparing;
//   - the reference-only files, which it never copies;
//   - trailing blank lines (the workflow registration commit), ignored when comparing;
//   - files the repository added itself, such as its CI workflow;
//   - its edits to files the reference has not changed since, or that merge cleanly
//     with the reference's, such as the commands in AGENTS.md.
// Where both changed the same lines, it takes the reference's version and the pull
// request says so. With no recorded release it cannot tell the repository's changes
// from missed ones, so it copies every difference and the pull request says that too.
//
// Usage: node factory-sync.mjs --reference <dir> --target <dir> --body <file> [--source owner/repo]
// Writes the changes into the target's working tree and the pull request body to <file>;
// writes nothing when the factory files are current.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

export const RELEASE_FILE = '.github/FACTORY_RELEASE';

export function isFactoryFile(p) {
  if (p === RELEASE_FILE) return false;
  if (p.startsWith('.github/')) return !p.startsWith('.github/skills/');
  return p === 'AGENTS.md' || p === 'CLAUDE.md' || p.startsWith('docs/factory/') || p.startsWith('scripts/');
}

// The places a factory repository has its own names: SETUP.md version A step 2, and what
// setup-org.ps1 writes in Edit-OwnerNames and Remove-ReferenceOnlyFiles. Each pattern's
// first group is the value; the reference's value is replaced, throughout that file, by
// the repository's. (README.md is not a factory file, so its links are never touched.)
export const LOCAL_VALUES = [
  { file: '.github/CODEOWNERS', pattern: /^\/\.github\/[ \t]+(\S+)/m },
  { file: '.github/merge-policy.yml', pattern: /^hold_notify:[^\n]*\n((?:[ \t]+-[^\n]*\n)+)/m },
  { file: '.github/merge-policy.yml', pattern: /^skills_repository:[ \t]*(\S+)/m },
  { file: '.github/workflows/skills-sync.yml', pattern: /uses:[ \t]*(\S+?)\/\.github\/workflows\/sync\.yml@/ },
  { file: 'scripts/setup-labels.ps1', pattern: /\[string\]\$Repo = "([^"]+)"/ },
  { file: 'docs/factory/README.md', pattern: /(\]\([^)\s]*SETUP\.md\))/ },
];

// The reference's version of a file, with the repository's own values written in.
export function localise(file, text, local) {
  if (text == null || local == null) return text ?? null;
  for (const rule of LOCAL_VALUES) {
    if (rule.file !== file) continue;
    const from = text.match(rule.pattern)?.[1];
    const to = local.match(rule.pattern)?.[1];
    if (from && to && from !== to) text = text.replaceAll(from, to);
  }
  return text;
}

// The list in setup-org.ps1, so the template and the sync leave out the same files.
export function referenceOnlyFiles(setupOrg) {
  const line = setupOrg.match(/^\$ReferenceOnlyFiles = (.+)$/m);
  if (!line) throw new Error('setup-org.ps1 no longer sets $ReferenceOnlyFiles');
  return [...line[1].matchAll(/"([^"]+)"/g)].map(m => m[1]);
}

const trimEnd = text => text.replace(/\n+$/, '');
const same = (a, b) => (a == null || b == null) ? a == b : trimEnd(a) === trimEnd(b);

export function gitMergeFile(ours, base, theirs) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'factory-sync-merge-'));
  try {
    const files = { ours, base, theirs };
    for (const [name, text] of Object.entries(files)) fs.writeFileSync(path.join(dir, name), text);
    const r = spawnSync('git', ['merge-file', '-p', ...Object.keys(files).map(n => path.join(dir, n))], { encoding: 'utf8' });
    if (r.error || r.status === null || r.status < 0 || r.status > 127) throw new Error(`git merge-file failed: ${r.error ?? r.stderr}`);
    return { clean: r.status === 0, text: r.stdout };
  }
  finally { fs.rmSync(dir, { recursive: true, force: true }); }
}

// ours: the repository's factory files; theirs: the reference's now; base: the reference's
// at the recorded release, or null when none is recorded. Each is a Map of path to text.
// Returns the changes to make ({ path, text or null to delete, how }), the files whose
// local changes were overwritten, and whether the release was unrecorded.
export function planSync({ ours, theirs, base, referenceOnly = [], merge = gitMergeFile }) {
  const paths = new Set([...ours.keys(), ...theirs.keys(), ...(base?.keys() ?? [])]);
  const changes = [];
  const overwritten = [];
  for (const p of [...paths].sort()) {
    if (!isFactoryFile(p) || referenceOnly.includes(p)) continue;
    const o = ours.get(p) ?? null;
    const t = localise(p, theirs.get(p), o);
    if (same(o, t)) continue;
    const take = (text, how) => changes.push({ path: p, text, how: how ?? (text === null ? 'deleted' : o === null ? 'added' : 'updated') });

    if (!base) {
      // Unrecorded: a file the reference does not have is the repository's own.
      if (t !== null) take(t, o === null ? 'added' : 'copied');
      continue;
    }
    const b = localise(p, base.get(p), o);
    if (same(b, t)) continue;                 // only the repository changed it
    if (same(o, b)) { take(t); continue; }    // only the reference changed it
    if (o !== null && b !== null && t !== null) {
      const m = merge(o.replace(/\n+$/, '\n'), b, t);
      if (m.clean) { if (!same(m.text, o)) take(m.text, 'merged'); continue; }
    }
    take(t, 'overwrote local changes');
    overwritten.push(p);
  }
  return { changes, overwritten, unrecorded: !base };
}

// --- The command -----------------------------------------------------------------

const git = (dir, ...args) => execFileSync('git', ['-C', dir, ...args], { encoding: 'utf8', maxBuffer: 64 << 20 });

export function readFactoryFiles(dir, rev, keep = isFactoryFile) {
  const files = new Map();
  for (const p of git(dir, 'ls-tree', '-r', '-z', '--name-only', rev).split('\0')) {
    if (p && keep(p)) files.set(p, git(dir, 'show', `${rev}:${p}`));
  }
  return files;
}

// What the sync compares in the reference, as git pathspecs.
const pathspecs = referenceOnly => ['.github', ':(exclude).github/skills', 'AGENTS.md', 'CLAUDE.md', 'docs/factory', 'scripts',
  ...referenceOnly.map(p => `:(exclude)${p}`)];

export function describe({ source, release, base, result, log }) {
  const short = release.slice(0, 7);
  const how = c => c.how === 'overwrote local changes' ? '**overwrote this repository\'s changes**' : c.how;
  const warnings = [];
  if (result.unrecorded) warnings.push(`This repository has no \`${RELEASE_FILE}\`, so the sync could not tell its own changes from ones it missed, and copied every difference. Check each file for a change of this repository's that should stay, and put it back on this branch.`);
  if (result.overwritten.length) warnings.push(`These files have changes here and in ${source} on the same lines, so the sync took ${source}'s version: ${result.overwritten.map(p => `\`${p}\``).join(', ')}. Put back any of this repository's changes that should stay, on this branch.`);
  return [
    'No ticket: the factory sync.',
    '',
    `Brings this repository's factory files up to [${source}@${short}](https://github.com/${source}/tree/${release}), the last commit on its \`master\` that changed them, and records it in \`${RELEASE_FILE}\`. This repository's owner names, its setup guide link, and its own changes the reference did not touch stay as they are.`,
    ...(warnings.length ? ['', `**Read this first.** ${warnings.join(' ')}`] : []),
    '',
    '## Goals',
    '',
    `- [x] The factory files match ${source}@${short}, keeping this repository's own names and changes`,
    '',
    '## Scope',
    '',
    ...result.changes.map(c => `- \`${c.path}\`: ${how(c)}`),
    `- \`${RELEASE_FILE}\`: ${short}`,
    '',
    '## Risks',
    '',
    `Factory files change how the factory works here: the workflows, the merge policy and the agents' instructions. A person reviewed and merged each change in ${source}; a person merges it here too.`,
    '',
    '## Rollback',
    '',
    'Revert this pull request. To skip this release, close the pull request instead: the sync leaves a closed one alone until the reference changes a factory file again.',
    '',
    '## Decisions',
    '',
    'None.',
    '',
    '## Evidence',
    '',
    `Commits to the factory files in ${source} since ${base ? `the last sync (${base.slice(0, 7)})` : 'an unknown release (the last five)'}:`,
    '',
    log.trim() || '- none listed',
    '',
    '## Scope added',
    '',
    'None.',
    '',
    '## Handoff',
    '',
    'Opened by the factory sync (`.github/workflows/factory-sync.yml`). Factory files never merge automatically: a person reviews and merges this.',
    '',
    '<!-- factory-notes:start -->',
    '<!-- factory-notes:end -->',
    '',
  ].join('\n');
}

function main(argv) {
  const args = {};
  for (let i = 0; i < argv.length; i += 2) args[argv[i].replace(/^--/, '')] = argv[i + 1];
  const { reference, target, body } = args;
  const source = args.source ?? 'viktoria-loe/Agentic-SDLC';
  if (!reference || !target || !body) throw new Error('usage: factory-sync.mjs --reference <dir> --target <dir> --body <file> [--source owner/repo]');

  const referenceOnly = referenceOnlyFiles(git(reference, 'show', 'HEAD:scripts/setup-org.ps1'));
  const keep = p => isFactoryFile(p) && !referenceOnly.includes(p);
  const specs = pathspecs(referenceOnly);
  const release = git(reference, 'log', '-1', '--format=%H', 'HEAD', '--', ...specs).trim();

  const recorded = fs.existsSync(path.join(target, RELEASE_FILE)) ? fs.readFileSync(path.join(target, RELEASE_FILE), 'utf8').trim() : '';
  const known = /^[0-9a-f]{40}$/.test(recorded) &&
    spawnSync('git', ['-C', reference, 'cat-file', '-e', `${recorded}^{commit}`]).status === 0;
  if (recorded && !known) console.log(`${RELEASE_FILE} names ${recorded.slice(0, 12)}, which is not a commit in the reference; syncing as if none were recorded.`);
  const base = known ? recorded : null;

  const result = planSync({
    ours: readFactoryFiles(target, 'HEAD', keep),
    theirs: readFactoryFiles(reference, release, keep),
    base: base ? readFactoryFiles(reference, base, keep) : null,
    referenceOnly,
  });
  if (!result.changes.length) {
    console.log(`The factory files are current with ${source}@${release.slice(0, 7)}.`);
    return;
  }

  for (const c of result.changes) {
    const full = path.join(target, c.path);
    if (c.text === null) fs.rmSync(full, { force: true });
    else { fs.mkdirSync(path.dirname(full), { recursive: true }); fs.writeFileSync(full, c.text); }
    console.log(`${c.path}: ${c.how}`);
  }
  fs.writeFileSync(path.join(target, RELEASE_FILE), release + '\n');

  const range = base ? [`${base}..${release}`] : ['-5', release];
  const log = git(reference, 'log', '--format=- %h %s', ...range, '--', ...specs);
  fs.writeFileSync(body, describe({ source, release, base, result, log }));
  console.log(`Synced to ${source}@${release.slice(0, 7)}${result.overwritten.length ? `; overwrote local changes in ${result.overwritten.join(', ')}` : ''}.`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main(process.argv.slice(2));
