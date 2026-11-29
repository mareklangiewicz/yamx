// Scaling workloads for the core (#24), the typed resolver (#25) and JSON
// export (#26): many records, long plain and quoted keys and values, escape
// and space runs, dense UTF-8 (#30) and late failures, for validate, parse,
// generate and json in every target, run through the CLIs. Each workload is
// a 15 s hang guard; timing alone is not a complexity proof (docs/quality.md).
//   node scripts/benchmark.mjs [--full] [--distribution]
// --distribution measures the standalone CLIs of each profile, each copied
// alone outside the checkout, and marks their lines `distribution: true`.
import { spawnSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { budgetCheck, deepBudget } from './deep-budget.mjs';
import { isolate } from './isolated-distribution.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const directory = mkdtempSync(join(tmpdir(), 'yamx-benchmark-'));
const input = join(directory, 'input');
const full = process.argv.includes('--full');
const distribution = process.argv.includes('--distribution');
const sizes = full ? [250, 1000, 4000] : [100, 400, 1600];
const isolated = distribution ? { M: isolate(root, 'M'), B: isolate(root, 'B') } : null;
const cli = (profile, language) => isolated ? join(isolated[profile].directory, `${language}-cli`) : join(root, 'src');
// Shapes named typed-* run with the typed resolver, all others with raw;
// validate and parse of raw shapes take none.
const resolver = (shape, operation) => shape.startsWith('typed-') ? ['--resolver', 'typed']
  : operation === 'generate' || operation === 'json' ? ['--resolver', 'raw'] : [];
const command = (language, run) => (profile, operation, shape, rs) =>
  [...run(join(cli(profile, language), `yamx-cli.${language === 'shell' ? 'sh' : language === 'js' ? 'mjs' : 'lua'}`)),
    '--profile', profile, ...resolver(shape, operation), ...(rs === '\n' ? [] : ['--rs', rs]), operation, input];
const targets = [
  ...['dash', 'bash', 'zsh'].map(shell => ({ name: shell, args: command('shell', path => [shell, path]) })),
  { name: 'node', args: command('js', path => [process.execPath, path]) },
  ...['lua5.1', 'luajit', 'lua5.4'].map(lua => ({ name: lua, args: command('lua', path => [lua, path]) })),
];

// A one-entry mapping: its YAML line and its records.
const entry = (yamlKey, key, kind, value, scalar = value) =>
  ({ yaml: `${yamlKey}: ${scalar}\n`, records: ['0|map||', `1|${kind}|${key}|${value}`] });
// Typed runs: the escaped spelling and what it decodes to.
const typedRuns = { 'typed-escapes': ['\\"\\\\', '"\\'], 'typed-controls': ['a\\nb\\tc\\r', 'a\nb\tc\r'] };
// Each shape gives the YAML text and the records parse emits for it, as lines
// that the caller ends with the shape's record terminator.
function workload(profile, shape, size) {
  if (profile === 'M') {
    const value = shape === 'long-value' ? `"${'a #b: c'.repeat(size * 4)}"` : '"value"';
    const count = shape === 'long-value' ? 1 : size;
    let yaml = '';
    const records = ['0|map||'];
    for (let i = 0; i < count; i++) { yaml += `key_${i}: ${value}\n`; records.push(`1|scalar|key_${i}|${value}`); }
    if (shape === 'late-duplicate') { yaml += 'key_0: "x"\n'; records.push('1|scalar|key_0|"x"'); }
    if (shape === 'late-invalid') { yaml += 'bad: "\0"\n'; records.push('1|scalar|bad|"\0"'); }
    return { yaml, records };
  }
  // Typed decodes every escape and quotes the string again on generate.
  if (shape in typedRuns) {
    const [escaped, decoded] = typedRuns[shape];
    return entry('key', 'key', 'str', decoded.repeat(size * 8), `"${escaped.repeat(size * 8)}"`);
  }
  // Dense 2-, 3- and 4-byte UTF-8: the shell od state machine and the
  // generate check of written bytes, the JS and Lua character scans.
  if (shape === 'typed-utf8') { const text = 'zażółć ✓ 𝄞 '.repeat(size * 8); return entry('key', 'key', 'str', text, `"${text}"`); }
  // The key ends at the next quote, so ' #' and ': ' inside it are key text.
  if (shape === 'quoted-key') { const key = `k${'a #b: c'.repeat(size * 4)}`; return entry(`"${key}"`, key, 'scalar', 'value'); }
  if (['long-key', 'long-plain', 'escapes', 'quoted-long', 'utf8', 'spaces', 'comment'].includes(shape)) {
    const key = shape === 'long-key' ? `key_${'x$./-'.repeat(size * 4)}` : 'key';
    const scalar = shape === 'long-plain' ? `a${'b:c#d|e'.repeat(size * 4)}`
      : shape === 'escapes' ? `"${'\\"\\\\'.repeat(size * 8)}"`
        // 1 MiB of one quoted line at the full size, with ' #' and ': ' inside.
        : shape === 'quoted-long' ? `"${'x #y: z '.repeat(size * 32)}"`
          : shape === 'utf8' ? `"${'zażółć ✓ 𝄞 '.repeat(size * 8)}"`
            : shape === 'spaces' ? `a${' '.repeat(size * 32)}b` : 'value';
    // A quadratic trim (BusyBox awk substr loops) exceeds the 15 s guard at the full size.
    const tail = shape === 'comment' ? `${' '.repeat(size * 256)}# ${'#'.repeat(size * 16)}` : '';
    return { ...entry(key, key, 'scalar', scalar), yaml: `${key}: ${scalar}${tail}\n` };
  }
  // Repeated child keys test mapping identity without growing path strings.
  let yaml = Array.from({ length: size }, (_, i) => `key_${i}:\n  items:\n    - "value"\n    - {}\n`).join('');
  const records = ['0|map||', ...Array.from({ length: size }, (_, i) =>
    [`1|map|key_${i}|`, '2|seq|items|', '3|scalar||"value"', '3|map||']).flat()];
  if (shape === 'late-duplicate') { yaml += 'key_0: x\n'; records.push('1|scalar|key_0|x'); }
  if (shape === 'late-invalid') { yaml += 'bad: "\0"\n'; records.push('1|scalar|bad|"\0"'); }
  return { yaml, records };
}

// One shape per distinct cost, with its plan: validate, parse and generate
// unless `ops` lists others, plus json with `json`. `shells` lists the shells
// a shape runs under, all by default, and json runs only under dash among
// them: their cost is in od, awk and sort, which every shell runs the same
// way. `only` names the one target, and `rs` the record terminator when not
// LF.
const shapes = {
  B: {
    nested: { json: true },
    'long-key': { json: true },
    'quoted-key': { shells: ['dash'] },
    escapes: { json: true },
    'quoted-long': { shells: ['dash'] },
    utf8: { shells: ['dash'] },
    'typed-escapes': {},
    // Typed strings holding LF need another record terminator (#22).
    'typed-controls': { json: true, shells: ['dash'], rs: '\x1e' },
    // utf8 measures the core's scans; this adds the typed write check and export.
    'typed-utf8': { ops: ['generate', 'json'], shells: ['dash'] },
    spaces: {},
    // The awk trim lives only in the shell library's validate.
    comment: { ops: ['validate'], only: 'dash' },
    'late-invalid': {},
  },
  M: { many: { json: true }, 'late-duplicate': {} },
};
const operations = plan => plan.ops ?? ['validate', 'parse', 'generate', ...(plan.json ? ['json'] : [])];
const shells = ['dash', 'bash', 'zsh'];
const measured = (target, plan, operation) => plan.only ? target.name === plan.only
  : !shells.includes(target.name) || (operation === 'json' ? ['dash'] : plan.shells ?? shells).includes(target.name);
// Each target gets its own hang guard (deep-budget.mjs).
const started = performance.now();
// The whole run has a budget too, so the deep job fits its timeout.
const withinRun = budgetCheck(`benchmark${distribution ? ' --distribution' : ''} run`, deepBudget.benchmarkRunMs);
let count = 0;
try {
  for (const target of targets) {
    const withinTarget = budgetCheck(`${target.name} benchmark target`, deepBudget.benchmarkTargetMs);
    for (const profile of ['B', 'M']) for (const [shape, plan] of Object.entries(shapes[profile])) {
      const rs = plan.rs ?? '\n';
      for (const size of sizes) {
        const { yaml, records } = workload(profile, shape, size);
        for (const operation of operations(plan)) {
          if (!measured(target, plan, operation)) continue;
          const text = operation === 'generate' ? records.map(record => record + rs).join('') : yaml;
          writeFileSync(input, text);
          const samples = [];
          for (let sample = 0; sample < (full ? 3 : 1); sample++) {
            withinTarget();
            withinRun();
            const [command, ...args] = target.args(profile, operation, shape, rs);
            const before = performance.now();
            const result = spawnSync(command, args, { cwd: root, stdio: ['ignore', 'ignore', 'pipe'], timeout: 15000 });
            if (result.error || result.signal) throw result.error || new Error(`${target.name}: ${result.signal}`);
            const expected = shape.startsWith('late-') ? 1 : 0;
            if (result.status !== expected)
              throw new Error(`${target.name} ${profile} ${shape} ${operation}: exit ${result.status}: ${result.stderr}`);
            samples.push(performance.now() - before);
          }
          samples.sort((a, b) => a - b);
          console.log(JSON.stringify({ ...(distribution ? { distribution: true } : {}), profile, target: target.name,
            shape, operation, size,
            bytes: Buffer.byteLength(text), medianMs: +samples[Math.floor(samples.length / 2)].toFixed(2) }));
          count++;
        }
      }
    }
    withinTarget.report();
  }
  withinRun.report();
  console.error(`PASS: ${distribution ? 'standalone' : 'src'} ${count} bounded workload measurements; ${((performance.now() - started) / 1000).toFixed(1)}s`);
} finally {
  rmSync(directory, { recursive: true, force: true });
  for (const copy of Object.values(isolated ?? {})) copy.close();
}
