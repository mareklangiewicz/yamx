// The standalone gate for one profile's dist/ files, each usage path copied
// alone outside the checkout (scripts/isolated-distribution.mjs):
// - the shared ShellSpec specification through each language's CLI, with
//   the other profile's examples skipped (YAMX_PROFILE);
// - spec/standalone.test.mjs: the fixed profile of every library and CLI.
//   node scripts/check-distribution.mjs --profile M|B [--shell SH | --lua LUA | --js]
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { alpineGate } from './gate-env.mjs';
import { isolate } from './isolated-distribution.mjs';
import { root } from './distribute.mjs';

const option = name => { const at = process.argv.indexOf(name); return at < 0 ? null : process.argv[at + 1]; };
const profile = option('--profile') ?? 'B';
if (!['M', 'B'].includes(profile)) throw new Error('unknown distribution profile');
const onlyShell = option('--shell');
const onlyLua = option('--lua');
const onlyJs = process.argv.includes('--js');
const all = !onlyShell && !onlyLua && !onlyJs;
const shellspec = process.env.SHELLSPEC ? resolve(process.env.SHELLSPEC)
  : existsSync(join(root, '.tools/shellspec/shellspec')) ? join(root, '.tools/shellspec/shellspec') : 'shellspec';
const temporary = isolate(root, profile);
const failures = [];
const env = { ...process.env, YAMX_PROFILE: profile, YAMX_DISTRIBUTION: temporary.directory };
function run(label, command, args, extra = {}) {
  console.log(`\n${label}`);
  const r = spawnSync(command, args, { cwd: root, env: { ...env, ...extra }, stdio: 'inherit', timeout: 120000 });
  if (r.error || r.signal || r.status !== 0) { failures.push(label); console.error(r.error || r.signal || r.status); }
}
const cli = language => join(temporary.directory, `${language}-cli`);
try {
  const shells = onlyShell ? [onlyShell] : all ? ['dash', 'bash', 'zsh', 'mksh', ...(alpineGate(env) ? ['/bin/ash'] : [])] : [];
  for (const shell of shells) {
    run(`Standalone ${profile} specification: ${shell}`, shellspec, ['--format', 'progress', '--skip-message', 'quiet', 'spec'],
      { YAMX_IMPL: 'shell', YAMX_SHELL: shell, YAMX_DIR: cli('shell') });
    run(`Standalone ${profile} libraries and CLIs: ${shell}`, process.execPath, ['--test', 'spec/standalone.test.mjs'],
      { YAMX_SHELL: shell });
  }
  if (all || onlyJs) run(`Standalone ${profile} specification: JavaScript`, shellspec, ['--format', 'progress', '--skip-message', 'quiet', 'spec'],
    { YAMX_IMPL: 'js', YAMX_DIR: cli('js') });
  for (const lua of onlyLua ? [onlyLua] : all ? ['lua5.1', 'luajit', 'lua5.4'] : []) {
    run(`Standalone ${profile} specification: ${lua}`, shellspec, ['--format', 'progress', '--skip-message', 'quiet', 'spec'],
      { YAMX_IMPL: 'lua', YAMX_LUA: lua, YAMX_DIR: cli('lua') });
    run(`Standalone ${profile} libraries and CLIs: ${lua}`, process.execPath, ['--test', 'spec/standalone.test.mjs'],
      { YAMX_LUA: lua });
  }
} finally { temporary.close(); }
console.log(`Standalone ${profile} gate: ${failures.length ? 'FAIL: ' + failures.join(', ') : 'PASS'}`);
process.exitCode = failures.length ? 1 : 0;
