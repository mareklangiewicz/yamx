import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { alpineGate } from './gate-env.mjs';
import { cleanTree, recordPass } from './gate-ledger.mjs';
import { gateTemporary } from './gate-temp.mjs';

const args = process.argv.slice(2);
if (args.length > 1 || (args.length && args[0] !== '--quick')) {
  console.error('usage: sh scripts/check.sh [--quick]');
  process.exit(2);
}
// --quick runs only the seconds-long drift, lint, guide and page checks. It is a
// development loop, not a gate: it never records a pass for the pre-push hook.
const quick = args[0] === '--quick';
const root = fileURLToPath(new URL('../', import.meta.url));
const alpine = alpineGate(process.env);
const temporary = gateTemporary(tmpdir());
const start = performance.now();
const startTree = quick ? null : cleanTree(root);
const failures = [];
const env = { ...process.env, TMPDIR: temporary };
const pinnedShellspec = join(root, '.tools/shellspec/shellspec');
const shellspec = env.SHELLSPEC || (existsSync(pinnedShellspec) ? pinnedShellspec : 'shellspec');
function run(label, command, args, extraEnv = {}) {
  console.log(`\n${label}`);
  const result = spawnSync(command, args, {
    cwd: root, env: { ...env, ...extraEnv }, stdio: 'inherit', timeout: 120000,
  });
  if (result.error || result.signal || result.status !== 0) {
    failures.push(label);
    console.error(result.error?.message || `Failed: ${label} (${result.signal || result.status})`);
  }
}
try {
  run('Distribution drift', process.execPath, ['scripts/distribute.mjs', '--check']);
  if (!quick) run('Distribution drift regression', process.execPath, ['--test', 'test/distribution.test.mjs']);
  run('Copy guide drift', process.execPath, ['scripts/copy-guide.mjs', '--check']);
  run('Copy guide examples and links', process.execPath, ['--test', 'test/copy-guide.test.mjs']);
  run('Page examples, playground logic, layouts and build', process.execPath, ['--test', 'test/site.test.mjs']);
  // Lint runs once, in the fast job and locally, with the pinned ShellCheck.
  if (!alpine) run('Static checks', 'sh', ['scripts/lint.sh']);
  run('Pre-push gate ledger', process.execPath, ['--test', 'test/gate-ledger.test.mjs']);
  run('Temporary directories of killed gates', process.execPath, ['--test', 'test/gate-temp.test.mjs']);
  run('Deep job budget', process.execPath, ['--test', 'test/deep-budget.test.mjs']);
  if (!quick) {
    // Skip lists are expected: shell-only groups, and one profile standalone.
    const spec = ['--format', 'progress', '--skip-message', 'quiet', 'spec'];
    for (const shell of ['dash', 'bash', 'zsh']) {
      run(`Required shell: ${shell}`, shell, ['-c', 'exit 0']);
      run(`Shared specification: ${shell}`, shellspec, spec, { YAMX_IMPL: 'shell', YAMX_SHELL: shell });
      for (const profile of ['M', 'B'])
        run(`Standalone ${profile}: ${shell}`, process.execPath, ['scripts/check-distribution.mjs', '--profile', profile, '--shell', shell]);
    }
    // mawk differs from gawk, the usual host awk; BusyBox awk runs in the
    // Alpine gate, which has no mawk.
    if (!alpine) {
      const shim = join(temporary, 'mawk-shim');
      mkdirSync(shim);
      writeFileSync(join(shim, 'awk'), '#!/bin/sh\nexec mawk "$@"\n', { mode: 0o755 });
      run('Shared specification: dash with mawk', shellspec, spec,
        { YAMX_IMPL: 'shell', YAMX_SHELL: 'dash', PATH: `${shim}:${env.PATH}` });
    }
    const luaFiles = ['yamx', 'yamx-typed', 'yamx-json', 'yamx-cli'].map(name => `'src/${name}.lua'`).join(', ');
    for (const lua of ['lua5.1', 'luajit', 'lua5.4']) {
      run(`Lua syntax: ${lua}`, lua, ['-e', `for _, f in ipairs({ ${luaFiles}, 'spec/lua_api.lua' }) do assert(loadfile(f)) end`]);
      run(`Shared specification: ${lua}`, shellspec, spec, { YAMX_IMPL: 'lua', YAMX_LUA: lua });
      run(`Lua API: ${lua}`, lua, ['spec/lua_api.lua']);
      for (const profile of ['M', 'B'])
        run(`Standalone ${profile}: ${lua}`, process.execPath, ['scripts/check-distribution.mjs', '--profile', profile, '--lua', lua]);
    }
    run('Shared specification: JavaScript', shellspec, spec, { YAMX_IMPL: 'js' });
    run('JS API, independent YAML readers and JSON.stringify', process.execPath, ['--test', 'spec/api.test.mjs']);
    for (const profile of ['M', 'B']) {
      run(`Standalone ${profile}: JavaScript`, process.execPath, ['scripts/check-distribution.mjs', '--profile', profile, '--js']);
      if (alpine) run(`Standalone ${profile}: BusyBox ash`, process.execPath, ['scripts/check-distribution.mjs', '--profile', profile, '--shell', '/bin/ash']);
    }
  }
} finally { rmSync(temporary, { recursive: true, force: true }); }
const elapsed = ((performance.now() - start) / 1000).toFixed(1);
console.log(`\n${quick ? 'Quick checks' : 'Gate'}: ${failures.length ? 'FAIL' : 'PASS'} in ${elapsed}s`);
if (!quick && !failures.length && startTree) {
  if (recordPass(root, startTree)) console.log(`Recorded tree ${startTree} for the pre-push hook.`);
  else console.log('Checkout changed during the gate; no pass recorded for the pre-push hook.');
}
if (failures.length) console.error(`Failed checks: ${failures.join(', ')}`);
process.exitCode = failures.length ? 1 : 0;
