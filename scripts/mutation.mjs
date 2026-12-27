// A small reviewed fault catalogue: each mutant gets its own disposable copy
// of the checkout, and must fail the checks named for it, both against src/
// and against the standalone files it is assembled into.
//   YAMX_SHELL=dash YAMX_LUA=lua5.1 node scripts/mutation.mjs [--skip-js|--js-only] [--only TEXT[|TEXT...]]
// --skip-js leaves out the JS mutants, which do not depend on the shell or
// Lua under test, and --js-only keeps only them; a deep step of their own runs
// them once. --only keeps the mutants whose name includes any of the
// |-separated TEXTs, for checking new or changed entries; the clean baselines
// then run once for the whole batch. A selection without mutants fails.
import { spawnSync } from 'node:child_process';
import { cpSync, existsSync, mkdtempSync, readFileSync, writeFileSync, rmSync, symlinkSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { budgetCheck, deepBudget } from './deep-budget.mjs';
import { assemble } from './distribute.mjs';
import { isolate } from './isolated-distribution.mjs';
import { profileFolders } from './usage-paths.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const shell = process.env.YAMX_SHELL || 'dash';
const lua = process.env.YAMX_LUA || 'lua5.1';
const skipJs = process.argv.includes('--skip-js');
const jsOnly = process.argv.includes('--js-only');
const only = process.argv.includes('--only') ? process.argv[process.argv.indexOf('--only') + 1].split('|') : [''];
const shellspec = process.env.SHELLSPEC ? resolve(process.env.SHELLSPEC)
  : existsSync(join(root, '.tools/shellspec/shellspec')) ? join(root, '.tools/shellspec/shellspec') : 'shellspec';

// [name, file, before, after, checks, profiles]. Checks are ShellSpec files
// under spec/, plus 'api' (spec/api.test.mjs) or 'lua-api' (spec/lua_api.lua)
// against src/ only. Profiles are the standalone profiles whose shared
// specification must catch the fault through the CLI; native-value guards
// have no record form, so they list none.
const mutations = [
  ['shell duplicate keys', 'src/yamx.sh', '*"$yamx__lf$key$yamx__lf"*) yamx__fail "$at" E_DUPLICATE', '*"$yamx__lf$key$yamx__lf"*) : "$at" E_DUPLICATE', ['core_spec.sh'], ['M', 'B']],
  ['shell crowded bucket check', 'src/yamx.sh', '    # A full coarse bucket: check it, then the fine one.\n    case $yamx__lf$stored$yamx__lf in', '    # A full coarse bucket: check it, then the fine one.\n    case x in', ['core_spec.sh'], ['B']],
  ['shell map scopes', 'src/yamx.sh', '      unset $list\n', '      : $list\n', ['core_spec.sh', 'cli_spec.sh'], ['B']],
  ['shell partial output', 'src/yamx.sh', '    (yamx__scan check) || yamx__finish "$?"', '    printf \'leak\\n\'; (yamx__scan check) || yamx__finish "$?"', ['core_spec.sh'], ['M', 'B']],
  ['shell wrong error line', 'src/yamx.sh', '    lineno=$((lineno + 1))\n', '    lineno=$((lineno + 2))\n', ['core_spec.sh'], ['M', 'B']],
  ['shell depth limit', 'src/yamx.sh', '*) yamx__fail "$lineno" E_DEPTH \'maximum depth is 32\' ;; esac\n        yamx__ascii', '*) ;; esac\n        yamx__ascii', ['core_spec.sh'], ['B']],
  ['shell comment trim', 'src/yamx.sh', '          yamx__rtrim "$yamx__acc$yamx__buf"\n          yamx__lexed=$yamx__out ;;', '          yamx__lexed=$yamx__acc$yamx__buf ;;', ['core_spec.sh'], ['B']],
  ['shell M scalar check', 'src/yamx.sh', '    case ${1#?} in *\'"\'?* | *\'\\\'*) return 1 ;; esac\n', '', ['core_spec.sh'], ['M']],
  ['shell quoted key text', 'src/yamx.sh', 'case $key in \'\' | *\\\\*) yamx__fail "$lineno" E_KEY', 'case $key in \'\') yamx__fail "$lineno" E_KEY', ['core_spec.sh'], ['B']],
  ['shell quote end parity', 'src/yamx.sh', 'if [ "$last" -gt 0 ]; then yamx__n=$(($# - last)); else yamx__n=$(($# - 1)); fi', 'yamx__n=0', ['core_spec.sh'], ['B']],
  ['shell UTF-8 surrogates', 'src/yamx.sh', '*"$yamx__xed"[$yamx__ra0bf]* | ', '', ['core_spec.sh', 'typed_spec.sh'], ['B']],
  ['shell UTF-8 C1 controls', 'src/yamx.sh', '*"$yamx__xc2"[$yamx__r809f]* | *"$yamx__u2028"*', '*"$yamx__u2028"*', ['core_spec.sh'], ['B']],
  ['shell document refused characters', 'src/yamx.sh', 'yamx__utf8text "$yamx__scalar" || yamx__fail', 'true || yamx__fail', ['core_spec.sh'], ['B']],
  ['shell ASCII outside quotes', 'src/yamx.sh', '  case $1 in *[$yamx__high]*) yamx__fail "$2" E_CHARACTER', '  case $1 in x) yamx__fail "$2" E_CHARACTER', ['core_spec.sh'], ['B']],
  ['shell written UTF-8 check', 'src/yamx.sh', '      yamx__utf8text "$1" || return 1 ;;', '      true || return 1 ;;', ['shell_spec.sh'], ['B']],
  ['shell LF value record', 'src/yamx.sh', '*"$yamx__lf"*) yamx__where E_RECORD', 'x) yamx__where E_RECORD', ['typed_spec.sh'], ['B']],
  ['shell key separator record', 'src/yamx.sh', 'case $key in *"$yamx__sep"*) yamx__fail "$lineno" E_RECORD', 'case $key in x) yamx__fail "$lineno" E_RECORD', ['cli_spec.sh'], ['B']],
  ['shell record terminator choice', 'src/yamx.sh', 'yamx__c0=$(printf \'\\001-\\010\\013', 'yamx__c0=$(printf \'\\001-\\013', ['cli_spec.sh'], ['B']],
  ['shell records across lines', 'src/yamx.sh', '[ -z "$eol" ] || rbuf=$rbuf$yamx__lf', ':', ['cli_spec.sh'], ['B']],
  ['shell generate depth limit', 'src/yamx.sh', '[ ${#depth} -le 2 ] && [ "$depth" -le 32 ] ||', 'true ||', ['cli_spec.sh'], ['B']],
  ['shell generate empty collections', 'src/yamx.sh', '[ "${1:--1}" -gt "$yamx__sdepth" ] || empty=1', '[ "${1:--1}" -gt "$yamx__sdepth" ] || :', ['core_spec.sh'], ['B']],
  ['shell backslash escaping', 'src/yamx.sh', '  case $yamx__out in *\\\\*) yamx__swap \'\\\' \'\\\\\' "$yamx__out" ;; esac\n', '', ['typed_spec.sh', 'json_spec.sh'], ['B']],
  ['shell LF escaping', 'src/yamx.sh', 'first=; else yamx__cat \'\\n\'; fi', 'first=; else yamx__cat \' \'; fi', ['cli_spec.sh', 'shell_spec.sh'], ['B']],
  ['shell TAB escaping', 'src/yamx.sh', '    *"$yamx__tab"*) yamx__swap "$yamx__tab" \'\\t\' "$yamx__out" ;;', '    *"$yamx__tab"*) ;;', ['typed_spec.sh', 'json_spec.sh'], ['B']],
  ['shell typed quote decoding', 'src/yamx-typed.sh', '\'"\'*) d=\'"\' ;;', '\'"\'*) d=\'\\"\' ;;', ['typed_spec.sh'], ['B']],
  ['shell typed safe range', 'src/yamx-typed.sh', '[ "$digits" -gt 9007199254740991 ]', '[ "$digits" -gt 9999999999999999 ]', ['typed_spec.sh'], ['B']],
  ['shell typed Norway words', 'src/yamx-typed.sh', '[Yy][Ee][Ss] | [Nn][Oo] |', '[Nn][Oo] |', ['typed_spec.sh'], ['B']],
  ['shell typed TAB decoding', 'src/yamx-typed.sh', 't*) d=$yamx__tab ;;', 't*) d=t ;;', ['typed_spec.sh'], ['B']],
  ['shell typed refused strings', 'src/yamx-typed.sh', '  yamx_is_string "$1" ||', '  true ||', ['typed_spec.sh'], ['B']],
  ['shell JSON closings', 'src/yamx-json.sh', 'while [ "$d" -ge "$next" ]; do', 'while [ "$d" -gt "$next" ]; do', ['json_spec.sh'], ['B']],
  ['shell JSON refused strings', 'src/yamx-json.sh', 'yamx_is_string "$2" && return 0', 'return 0', ['shell_spec.sh'], ['B']],
  ['shell CLI typed resolver', 'src/yamx-cli.sh', '  \'\'|raw|typed) ;;', '  \'\'|raw) ;;\n  typed) resolver=raw ;;', ['typed_spec.sh'], ['M', 'B']],
  ['shell CLI resolver file', 'src/yamx-cli.sh', '    resolver=yamx_cli ;;', '    resolver=raw ;;', ['cli_spec.sh'], ['B']],

  ['JS duplicate keys', 'src/yamx.mjs', "if (frame.node.has(key)) fail('E_DUPLICATE'", "if (false) fail('E_DUPLICATE'", ['core_spec.sh'], ['B']],
  ['JS NUL acceptance', 'src/yamx.mjs', 'if (code === 10 || (code >= 32 && code <= 126)', 'if (code === 10 || code === 0 || (code >= 32 && code <= 126)', ['core_spec.sh'], ['B']],
  // The CLIs print the message, so only the API sees the line property.
  ['JS wrong error line', 'src/yamx.mjs', 'this.line = line;', 'this.line = line + 1;', ['api'], []],
  ['JS sparse arrays', 'src/yamx.mjs', 'if (!Object.hasOwn(node, i))', 'if (false)', ['api'], []],
  ['JS cycles', 'src/yamx.mjs', 'if (ancestors.has(node))', 'if (false)', ['api'], []],
  ['JS quoted key text', 'src/yamx.mjs', '/^[\\x20\\x21\\x23-\\x5b\\x5d-\\x7e]+$/', '/^[\\x20-\\x7e]+$/', ['core_spec.sh'], ['B']],
  ['JS UTF-8 C1 controls', 'src/yamx.mjs', 'code >= 0xa0 && code <= 0xfffd', 'code >= 0x80 && code <= 0xfffd', ['core_spec.sh'], ['B']],
  ['JS ASCII outside quotes', 'src/yamx.mjs', "if (/[^\\x20-\\x7e]/.test(text)) fail('E_CHARACTER'", "if (false) fail('E_CHARACTER'", ['core_spec.sh'], ['B']],
  ['JS record characters', 'src/yamx.mjs', "context === 'record' ? code >= 0x80", "context === 'none' ? code >= 0x80", ['typed_spec.sh'], ['B']],
  ['JS node lines', 'src/yamx.mjs', '&& !--n) return index + 1;', '&& !--n) return index + 2;', ['cli_spec.sh'], ['B']],
  ['JS typed escapes', 'src/yamx-typed.mjs', "['r', '\\r']]);", "['r', '\\r'], ['N', 'N']]);", ['typed_spec.sh'], ['B']],
  ['JS typed case forms', 'src/yamx-typed.mjs', '!excluded.has(text.toLowerCase())', '!excluded.has(text)', ['typed_spec.sh'], ['B']],
  ['JS typed TAB escape', 'src/yamx-typed.mjs', "['t', '\\t'], ", '', ['typed_spec.sh'], ['B']],
  ['JS JSON backslash escaping', 'src/yamx-json.mjs', 'text.replace(/[\\\\"\\n\\t\\r]/g,', 'text.replace(/["\\n\\t\\r]/g,', ['json_spec.sh'], ['B']],
  ['JS CLI record duplicates', 'src/yamx-cli.mjs', "if (parent.has(key)) fail('E_DUPLICATE'", "if (false) fail('E_DUPLICATE'", ['cli_spec.sh'], ['B']],
  ['JS CLI partial output', 'src/yamx-cli.mjs', "let output = '';", "process.stdout.write('leak\\n'); let output = '';", ['core_spec.sh'], ['M', 'B']],
  ['JS CLI LF value record', 'src/yamx-cli.mjs', "typeof value === 'string' && value.includes('\\n')", 'false', ['typed_spec.sh'], ['B']],
  ['JS CLI key separator record', 'src/yamx-cli.mjs', 'if (depth && key.includes(sep))', 'if (false)', ['cli_spec.sh'], ['B']],
  ['JS CLI record terminator choice', 'src/yamx-cli.mjs', '[\\x01-\\x08\\x0a-\\x0c', '[\\x01-\\x0c', ['cli_spec.sh'], ['B']],

  ['Lua duplicate keys', 'src/yamx.lua', "if frame.keys[key] then fail('E_DUPLICATE'", "if false then fail('E_DUPLICATE'", ['core_spec.sh'], ['B']],
  ['Lua byte gate', 'src/yamx.lua', "document = '^[\\32-\\126\\10]*()'", "document = '^[\\9-\\126]*()'", ['core_spec.sh'], ['B']],
  ['Lua quoted key text', 'src/yamx.lua', "and not key:find('[\"\\\\]')", '', ['core_spec.sh'], ['B']],
  ['Lua UTF-8 surrogates', 'src/yamx.lua', 'b1 == 237 and 159 or 191', '191', ['core_spec.sh'], ['B']],
  ['Lua ASCII outside quotes', 'src/yamx.lua', "if text:find('[^\\32-\\126]') then fail('E_CHARACTER'", "if false then fail('E_CHARACTER'", ['core_spec.sh'], ['B']],
  ['Lua record characters', 'src/yamx.lua', "utf8_length(text, at, context == 'record')", 'utf8_length(text, at, false)', ['typed_spec.sh'], ['B']],
  ['Lua node lines', 'src/yamx.lua', 'if n == 0 then return line end', 'if n == 0 then return line + 1 end', ['cli_spec.sh'], ['B']],
  ['Lua sparse lists', 'src/yamx.lua', 'if largest ~= count then', 'if false then', ['lua-api'], []],
  ['Lua typed null', 'src/yamx-typed.lua', 'local words = { null = M.null,', 'local words = { null = false,', ['typed_spec.sh'], ['B']],
  ['Lua typed safe range', 'src/yamx-typed.lua', 'return #digits < 16 or', 'return #digits < 17 or', ['typed_spec.sh'], ['B']],
  ['Lua typed TAB escape', 'src/yamx-typed.lua', " t = '\\t',", '', ['typed_spec.sh'], ['B']],
  ['Lua JSON separators', 'src/yamx-json.lua', "i < #value and ',\\n' or '\\n'", "'\\n'", ['json_spec.sh'], ['B']],
  ['Lua JSON TAB escape', 'src/yamx-json.lua', "['\\t'] = '\\\\t', ", '', ['json_spec.sh'], ['B']],
  ['Lua CLI TAB and CR records', 'src/yamx-cli.lua', "yamx.unsupported_byte(checked, 'record', profile)", "yamx.unsupported_byte(checked, 'document', profile)", ['cli_spec.sh'], ['B']],
  ['Lua CLI LF value record', 'src/yamx-cli.lua', "type(value) == 'string' and value:find('\\n', 1, true)", 'false', ['typed_spec.sh'], ['B']],
  ['Lua CLI key separator record', 'src/yamx-cli.lua', 'depth > 0 and key:find(sep, 1, true)', 'false', ['cli_spec.sh'], ['B']],
  ['Lua CLI record terminator choice', 'src/yamx-cli.lua', " or rs == '\\t'", '', ['cli_spec.sh'], ['B']],
].filter(([name]) => (name.startsWith('JS ') ? !skipJs : !jsOnly) && only.some(text => name.includes(text)));
// A typo in --only must not pass as a clean 0/0 run.
if (!mutations.length) throw new Error('no mutant matches the selection');

const implementation = file => file.endsWith('.mjs') ? 'js' : file.endsWith('.lua') ? 'lua' : 'shell';
const specEnv = impl => impl === 'js' ? { YAMX_IMPL: 'js' } : impl === 'lua' ? { YAMX_IMPL: 'lua', YAMX_LUA: lua }
  : { YAMX_IMPL: 'shell', YAMX_SHELL: shell };
// Run checks in a checkout copy; extra selects a standalone CLI directory.
function run(directory, impl, checks, extra = {}) {
  const results = [];
  const specs = checks.filter(check => check.endsWith('.sh')).map(name => `spec/${name}`);
  const options = { cwd: directory, encoding: 'utf8', timeout: 120000, maxBuffer: 16 * 1024 * 1024 };
  if (specs.length) results.push(['shellspec', spawnSync(shellspec, ['--format', 'progress', '--skip-message', 'quiet', ...specs],
    { ...options, env: { ...process.env, ...specEnv(impl), ...extra } })]);
  if (checks.includes('api') && !extra.YAMX_DIR) results.push(['api', spawnSync(process.execPath, ['--test', 'spec/api.test.mjs'], options)]);
  if (checks.includes('lua-api') && !extra.YAMX_DIR) results.push(['lua-api', spawnSync(lua, ['spec/lua_api.lua'], options)]);
  for (const [, result] of results)
    // Crashes and timeouts are infrastructure failures, never evidence of detection.
    if (result.error || result.signal) throw result.error || new Error(`check ${result.signal}`);
  return results;
}
// A detection is a failed assertion, not a crashed check.
const detected = ([kind, result]) => result.status !== 0 && (kind === 'shellspec'
  ? /\d+ examples?, [1-9]\d* failures?/.test(result.stdout)
  : kind === 'api' ? /ERR_ASSERTION|AssertionError/.test(result.stdout + result.stderr)
    : /lua_api\.lua:\d+:/.test(result.stderr));
const passed = results => results.every(([, result]) => result.status === 0);
const report = results => results.map(([kind, r]) => `${kind}: ${r.stdout.slice(-2000)}\n${r.stderr.slice(-2000)}`).join('\n');
const standaloneDir = (copy, impl) => join(copy.directory, `${impl === 'js' ? 'js' : impl === 'lua' ? 'lua' : 'shell'}-cli`);

// One run, baselines included, must fit the deep job's budget.
const withinRun = budgetCheck(`mutation run under ${shell} and ${lua}`, deepBudget.mutationRunMs);
// Clean baselines: every listed check against src/ and every standalone CLI.
const impls = [...new Set(mutations.map(([, file]) => implementation(file)))];
for (const impl of impls) {
  const checks = [...new Set(mutations.filter(([, file]) => implementation(file) === impl).flatMap(m => m[4]))];
  const baseline = run(root, impl, checks);
  if (!passed(baseline)) throw new Error(`Clean ${impl} baseline must pass:\n${report(baseline)}`);
  for (const profile of ['M', 'B']) {
    const copy = isolate(root, profile);
    try {
      const standalone = run(root, impl, checks, { YAMX_DIR: standaloneDir(copy, impl), YAMX_PROFILE: profile });
      if (!passed(standalone)) throw new Error(`Clean standalone ${profile} ${impl} baseline must pass:\n${report(standalone)}`);
    } finally { copy.close(); }
  }
}

let survivors = 0;
for (const [name, file, before, after, checks, profiles] of mutations) {
  withinRun();
  const directory = mkdtempSync(join(tmpdir(), 'yamx-mutant-'));
  try {
    for (const entry of ['LICENSE', '.shellspec', 'src', 'spec', 'scripts', 'dist'])
      cpSync(join(root, entry), join(directory, entry), { recursive: true });
    symlinkSync(join(root, 'node_modules'), join(directory, 'node_modules'), 'dir');
    const path = join(directory, file);
    const source = readFileSync(path, 'utf8');
    if (!source.includes(before)) throw new Error(`Stale mutation: ${name}`);
    // Some faults affect both parse and generate; replace every matching site.
    writeFileSync(path, source.replaceAll(before, after));
    const impl = implementation(file);
    const syntax = impl === 'lua' ? spawnSync(lua, ['-e', `assert(loadfile(${JSON.stringify(path)}))`], { encoding: 'utf8' })
      : impl === 'js' ? spawnSync(process.execPath, ['--check', path], { encoding: 'utf8' })
        : file.endsWith('.sh') ? spawnSync(shell, ['-n', path], { encoding: 'utf8' }) : { status: 0 };
    if (syntax.error || syntax.status !== 0) throw new Error(`Invalid mutant ${name}: ${syntax.stderr}`);
    for (const [profile, folder] of Object.entries(profileFolders))
      for (const [artifact, text] of assemble(directory, profile)) writeFileSync(join(directory, 'dist', folder, artifact), text);
    const results = run(directory, impl, checks);
    if (results.some(r => r[1].status !== 0 && !detected(r)))
      throw new Error(`Mutant ${name} failed without an assertion; investigate infrastructure:\n${report(results)}`);
    if (!results.some(detected)) { survivors++; console.error(`SURVIVED: ${name}`); continue; }
    for (const profile of profiles) {
      const copy = isolate(directory, profile);
      try {
        const standalone = run(directory, impl, checks, { YAMX_DIR: standaloneDir(copy, impl), YAMX_PROFILE: profile });
        if (!standalone.some(detected)) throw new Error(`Standalone ${profile} mutant ${name} not detected:\n${report(standalone)}`);
      } finally { copy.close(); }
    }
    console.log(`DETECTED${profiles.length ? ` (standalone ${profiles.join('+')} too)` : ''}: ${name}`);
  } finally { rmSync(directory, { recursive: true, force: true }); }
}
withinRun.report();
console.log(`${mutations.length - survivors}/${mutations.length} faults detected under ${shell} and ${lua}${skipJs ? ', JS skipped' : jsOnly ? ', JS only' : ''}`);
process.exitCode = survivors ? 1 : 0;
