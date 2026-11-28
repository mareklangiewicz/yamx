// Explicit, readable assembly of dist/ (#21); no runtime bundler or consumer
// build step. Each profile directory holds the same 12 files: the core, the
// typed resolver, the JSON add-on and the CLI, in shell, JS and Lua.
// - The cores and CLIs are specialized: each keeps one profile's sections
//   (@minimal / @balanced), drops the combined-only ones (@combined), and
//   has its one profile fixed, with no profile argument.
// - The add-ons are profile-free: each profile gets the same file, with only
//   that profile's provenance header added.
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { profileFolders } from './usage-paths.mjs';

export const root = fileURLToPath(new URL('../', import.meta.url));
export const cores = ['yamx.sh', 'yamx.mjs', 'yamx.lua'];
export const addOns = ['yamx-typed.awk', 'yamx-typed.mjs', 'yamx-typed.lua', 'yamx-json.sh', 'yamx-json.mjs', 'yamx-json.lua'];
export const clis = ['yamx-cli.sh', 'yamx-cli.mjs', 'yamx-cli.lua'];
export const files = [...cores, ...addOns, ...clis];

function replace(source, before, after) {
  if (!source.includes(before)) throw new Error(`Stale assembly anchor: ${before}`);
  return source.replaceAll(before, after);
}
// A pattern replacement that must match exactly `count` times.
function replaceCount(source, pattern, after, count) {
  const found = source.match(pattern)?.length ?? 0;
  if (found !== count) throw new Error(`Stale assembly anchor: ${pattern} (${found} of ${count})`);
  return source.replace(pattern, after);
}
// LICENSE is the single source of truth for the generated notice.
export function licenseNotice(text) {
  const lines = text.split('\n');
  const copyright = lines.find(line => /^Copyright \(c\) \S/.test(line));
  if (lines[0] !== 'MIT License' || !copyright) throw new Error('LICENSE must be MIT with a copyright line');
  return `${copyright}\nSPDX-License-Identifier: MIT\nLicense text: https://github.com/mareklangiewicz/yamx/blob/main/LICENSE\n`;
}
// Keep the lines of one profile's sections and of no combined-only section.
function select(source, profile) {
  let section;
  const keep = profile === 'M' ? 'minimal' : 'balanced';
  const result = source.split(/(?<=\n)/).filter(line => {
    const marker = /^(?:#|--|\/\/) @(minimal|balanced|combined)-(begin|end)\n$/.exec(line);
    if (marker) {
      if (marker[2] === 'begin') {
        if (section) throw new Error('Nested profile section');
        section = marker[1];
      } else {
        if (section !== marker[1]) throw new Error('Unmatched profile section');
        section = undefined;
      }
      return false;
    }
    return !section || section === keep;
  }).join('');
  if (section) throw new Error('Unclosed profile section');
  return result;
}

// One profile, fixed: no profile argument, and no other profile accepted.
const specialize = {
  'yamx.sh': (s, p) => {
    s = replace(s, 'for YAM(M) and YAM(B)', `for YAM(${p})`);
    s = replace(s, '[--profile M|B]', `[--profile ${p}]`);
    s = replace(s, '  profile=B\n', `  profile=${p}\n`);
    return replace(s, 'case $profile in M|B)', `case $profile in ${p})`);
  },
  'yamx.mjs': (s, p) => {
    s = replace(s, 'for YAM(M) and YAM(B)', `for YAM(${p})`);
    s = replaceCount(s, /, profile = 'B'\) \{\n {2}checkProfile\(profile\);\n/g, `) {\n  const profile = '${p}';\n`, 5);
    return replace(s, "export function validate(text, fromScalar, profile = 'B') { parse(text, fromScalar, profile); }",
      'export function validate(text, fromScalar) { parse(text, fromScalar); }');
  },
  'yamx.lua': (s, p) => {
    s = replace(s, 'for YAM(M) and YAM(B)', `for YAM(${p})`);
    s = replaceCount(s, /, profile\)\n {2}profile = check_profile\(profile\)\n/g, `)\n  local profile = '${p}'\n`, 5);
    return replace(s, 'function M.validate(text, from_scalar, profile) M.parse(text, from_scalar, profile) end',
      'function M.validate(text, from_scalar) M.parse(text, from_scalar) end');
  },
  'yamx-cli.sh': (s, p) => {
    s = replace(s, '[--profile M|B]', `[--profile ${p}]`);
    s = replace(s, '\nprofile=B\n', `\nprofile=${p}\n`);
    return replace(s, 'case $profile in M|B)', `case $profile in ${p})`);
  },
  'yamx-cli.mjs': (s, p) => {
    s = replace(s, '[--profile M|B]', `[--profile ${p}]`);
    s = replace(s, "{ '--profile': 'B',", `{ '--profile': '${p}',`);
    return replace(s, "if (!['M', 'B'].includes(profile))", `if (profile !== '${p}')`);
  },
  'yamx-cli.lua': (s, p) => {
    s = replace(s, '[--profile M|B]', `[--profile ${p}]`);
    s = replace(s, "{ ['--profile'] = 'B',", `{ ['--profile'] = '${p}',`);
    return replace(s, "if profile ~= 'M' and profile ~= 'B' then", `if profile ~= '${p}' then`);
  },
};

export function assemble(directory = root, profile = 'M') {
  if (!profileFolders[profile]) throw new Error('unknown distribution profile');
  const read = name => readFileSync(join(directory, name), 'utf8');
  const sources = Object.fromEntries(files.map(name => [name, read(`src/${name}`)]));
  const notice = licenseNotice(read('LICENSE'));
  const revision = createHash('sha256').update(read('scripts/distribute.mjs'));
  for (const [name, source] of Object.entries(sources)) revision.update(`\0${name}\0${source}`);
  // A content-addressed source revision works in archives and dirty checkouts
  // too; a commit id here would become stale or need a self-referential commit.
  const provenance = `Generated by scripts/distribute.mjs for YAM(${profile}); do not edit.\n`
    + `Source revision (SHA-256): ${revision.digest('hex')}\n${notice}`;
  const header = prefix => provenance.split('\n').filter(Boolean).map(line => `${prefix} ${line}\n`).join('');
  const comment = name => name.endsWith('.lua') ? '--' : name.endsWith('.mjs') ? '//' : '#';
  return new Map(files.map(name => {
    let source = sources[name];
    if (specialize[name]) source = specialize[name](select(source, profile), profile);
    // A shebang must stay the first line.
    const shebang = source.startsWith('#!') ? source.slice(0, source.indexOf('\n') + 1) : '';
    return [name, shebang + header(comment(name)) + source.slice(shebang.length)];
  }));
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const mode = process.argv[2];
  if (mode && mode !== '--check') throw new Error('usage: node scripts/distribute.mjs [--check]');
  for (const [profile, folder] of Object.entries(profileFolders)) {
    for (const [name, source] of assemble(root, profile)) {
      const path = join(root, 'dist', folder, name);
      if (mode === '--check') {
        let current;
        try { current = readFileSync(path, 'utf8'); } catch { current = undefined; }
        if (current !== source) throw new Error(`Stale distribution: ${folder}/${name}; run node scripts/distribute.mjs`);
      } else { mkdirSync(dirname(path), { recursive: true }); writeFileSync(path, source); }
    }
  }
}
