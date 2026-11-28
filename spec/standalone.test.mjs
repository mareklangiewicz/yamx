// The standalone files of one profile (run by scripts/check-distribution.mjs,
// which sets YAMX_DISTRIBUTION and YAMX_PROFILE): each usage path's directory
// holds exactly its files, every library and CLI there has the one profile
// fixed with no profile argument, and the other profile is refused. The
// shared specification covers the rest of the CLI contract; the copy guide
// test runs every documented snippet.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { readdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';
import { usagePaths } from '../scripts/usage-paths.mjs';

const distribution = process.env.YAMX_DISTRIBUTION;
const profile = process.env.YAMX_PROFILE;
const other = profile === 'M' ? 'B' : 'M';
const skip = !distribution && 'needs YAMX_DISTRIBUTION (scripts/check-distribution.mjs)';
const at = key => join(distribution, key);
// A document of both profiles, and one that only B accepts.
const both = 'name: "yamx"\n';
const onlyB = 'name: yamx\n';

test('each usage path directory holds exactly its files', { skip }, () => {
  for (const { key, files } of usagePaths) assert.deepEqual(readdirSync(at(key)).sort(), [...files].sort(), key);
});

test('the JS libraries have the one profile, ignoring any profile argument', { skip }, async () => {
  const core = await import(pathToFileURL(join(at('js-json'), 'yamx.mjs')).href);
  const typed = await import(pathToFileURL(join(at('js-json'), 'yamx-typed.mjs')).href);
  const { toJSON } = await import(pathToFileURL(join(at('js-json'), 'yamx-json.mjs')).href);
  assert.equal(core.parse.length + core.generate.length + core.isScalar.length, 2 + 2 + 1);
  assert.equal(toJSON(core.parse(both, typed.fromScalar)), '{\n  "name": "yamx"\n}\n');
  const value = new Map([['name', 'yamx']]);
  // JSON export accepts what the core's profile can write: M holds strings only.
  if (profile === 'M') assert.throws(() => toJSON(new Map([['a', 1]])), { code: 'E_SCALAR', line: 2 });
  else assert.equal(toJSON(new Map([['a', 1]])), '{\n  "a": 1\n}\n');
  if (profile === 'M') {
    assert.throws(() => core.parse(onlyB, undefined, 'B'), { code: 'E_SYNTAX', line: 1 });
    assert.equal(core.isScalar('yamx', 'B'), false);
    assert.equal(core.generate(value, typed.toScalar), 'name: "yamx"\n');
  } else {
    assert.equal(core.parse(onlyB, undefined, 'M').get('name'), 'yamx');
    assert.equal(core.generate(value, typed.toScalar), 'name: yamx\n');
  }
});

test('the Lua libraries have the one profile, loaded with require from their directory only', { skip }, () => {
  const script = join(distribution, 'standalone.lua');
  writeFileSync(script, `package.path = ${JSON.stringify(`${at('lua-json')}/?.lua`)}
local yamx, typed, json = require('yamx'), require('yamx-typed'), require('yamx-json')
assert(json.to_json(yamx.parse(${JSON.stringify(both)}, typed.from_scalar)) == '{\\n  "name": "yamx"\\n}\\n')
local ok, err = pcall(yamx.parse, ${JSON.stringify(onlyB)}, nil, '${other}')
if '${profile}' == 'M' then assert(not ok and err.code == 'E_SYNTAX', tostring(err))
else assert(ok, tostring(err)) end
local written = yamx.generate(yamx.map({ { 'name', 'yamx' } }), typed.to_scalar)
assert(written == (${JSON.stringify(profile)} == 'M' and 'name: "yamx"\\n' or 'name: yamx\\n'), written)
print('standalone Lua passed')
`);
  const r = spawnSync(process.env.YAMX_LUA || 'lua5.1', [script], { encoding: 'utf8', timeout: 5000,
    env: { ...process.env, LUA_PATH: '/nonexistent/?.lua', LUA_CPATH: '/nonexistent/?.so' } });
  assert.ifError(r.error);
  assert.equal(r.stderr, '');
  assert.equal(r.stdout, 'standalone Lua passed\n');
});

test('the shell library has the one profile and refuses the other', { skip }, () => {
  const shell = process.env.YAMX_SHELL || 'dash';
  const run = (args, input) => spawnSync(shell, ['-c', '. ./yamx.sh && yamx_parse "$@" -', 'sh', ...args],
    { cwd: at('shell-core'), input, encoding: 'utf8', timeout: 5000 });
  assert.equal(run([], both).status, 0);
  const refused = run(['--profile', other], both);
  assert.equal(refused.status, 2);
  assert.equal(refused.stdout, '');
  assert.match(refused.stderr, new RegExp(`unknown profile: ${other}`));
  assert.equal(run([], onlyB).status, profile === 'M' ? 1 : 0);
  // The JSON add-on checks records with the core's profile, as toJSON does.
  const json = input => spawnSync(shell, ['-c', '. ./yamx.sh && . ./yamx-json.sh && yamx_json -'],
    { cwd: at('shell-json'), input, encoding: 'utf8', timeout: 5000 });
  assert.equal(json('0|map||\n1|str|a|x\n').stdout, '{\n  "a": "x"\n}\n');
  const integer = json('0|map||\n1|int|a|1\n');
  if (profile === 'M') assert.match(integer.stderr, /^E_SCALAR line 2:/);
  else assert.equal(integer.stdout, '{\n  "a": 1\n}\n');
});

test('every CLI has the one profile as its default and refuses the other', { skip }, () => {
  const document = join(distribution, 'doc.yaml');
  writeFileSync(document, onlyB);
  const commands = {
    shell: [process.env.YAMX_SHELL || 'dash', join(at('shell-cli'), 'yamx-cli.sh')],
    js: [process.execPath, join(at('js-cli'), 'yamx-cli.mjs')],
    lua: [process.env.YAMX_LUA || 'lua5.1', join(at('lua-cli'), 'yamx-cli.lua')],
  };
  for (const [language, [command, cli]] of Object.entries(commands)) {
    const run = (...args) => spawnSync(command, [cli, ...args], { encoding: 'utf8', timeout: 5000 });
    const refused = run('--profile', other, 'validate', document);
    assert.equal(refused.status, 2, `${language}: ${refused.stderr}`);
    assert.equal(refused.stdout, '');
    assert.equal(run('--profile', profile, 'validate', document).status, profile === 'M' ? 1 : 0, language);
    assert.equal(run('validate', document).status, profile === 'M' ? 1 : 0, language);
    assert.match(run('parse').stderr, new RegExp(`\\[--profile ${profile}\\]`), language);
  }
});
