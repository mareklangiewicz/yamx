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
// Typed strings holding LF need another record terminator (#22).
const terminator = shape => shape === 'typed-controls' ? '\x1e' : '\n';
const command = (language, run) => (profile, operation, shape) =>
  [...run(join(cli(profile, language), `yamx-cli.${language === 'shell' ? 'sh' : language === 'js' ? 'mjs' : 'lua'}`)),
    '--profile', profile, ...resolver(shape, operation),
    ...(terminator(shape) === '\n' ? [] : ['--rs', terminator(shape)]), operation, input];
const targets = [
  ...['dash', 'bash', 'zsh'].map(shell => ({ name: shell, args: command('shell', path => [shell, path]) })),
  { name: 'node', args: command('js', path => [process.execPath, path]) },
  ...['lua5.1', 'luajit', 'lua5.4'].map(lua => ({ name: lua, args: command('lua', path => [lua, path]) })),
];

// Each shape gives the YAML text and the records parse emits for it.
function workload(profile, shape, size) {
  if (profile === 'M') {
    const value = shape === 'long-value' ? `"${'a #b: c'.repeat(size * 4)}"` : '"value"';
    const count = shape === 'long-value' ? 1 : size;
    let yaml = '';
    let records = '0|map||\n';
    for (let i = 0; i < count; i++) { yaml += `key_${i}: ${value}\n`; records += `1|scalar|key_${i}|${value}\n`; }
    if (shape === 'late-duplicate') { yaml += 'key_0: "x"\n'; records += '1|scalar|key_0|"x"\n'; }
    if (shape === 'late-invalid') { yaml += 'bad: "\0"\n'; records += '1|scalar|bad|"\0"\n'; }
    return { yaml, records };
  }
  // Typed decodes every escape and quotes the string again on generate.
  if (shape === 'typed-escapes') {
    const decoded = '"\\'.repeat(size * 8);
    return { yaml: `key: "${'\\"\\\\'.repeat(size * 8)}"\n`, records: `0|map||\n1|str|key|${decoded}\n` };
  }
  // \n, \t and \r decode to control bytes, travelling in \036 records.
  if (shape === 'typed-controls') {
    const decoded = 'a\nb\tc\r'.repeat(size * 8);
    return { yaml: `key: "${'a\\nb\\tc\\r'.repeat(size * 8)}"\n`, records: `0|map||\x1e1|str|key|${decoded}\x1e` };
  }
  // 1 MiB of one quoted line at the full size, with ' #' and ': ' inside.
  if (shape === 'quoted-long') {
    const scalar = `"${'x #y: z '.repeat(size * 32)}"`;
    return { yaml: `key: ${scalar}\n`, records: `0|map||\n1|scalar|key|${scalar}\n` };
  }
  // The key ends at the next quote, so ' #' and ': ' inside it are key text.
  if (shape === 'quoted-key') {
    const key = `k${'a #b: c'.repeat(size * 4)}`;
    return { yaml: `"${key}": value\n`, records: `0|map||\n1|scalar|${key}|value\n` };
  }
  // Dense 2-, 3- and 4-byte UTF-8: the shell od state machine and the
  // generate check of written bytes, the JS and Lua character scans.
  if (shape === 'utf8' || shape === 'typed-utf8') {
    const text = 'zażółć ✓ 𝄞 '.repeat(size * 8);
    const kind = shape === 'utf8' ? 'scalar' : 'str';
    const value = shape === 'utf8' ? `"${text}"` : text;
    return { yaml: `key: "${text}"\n`, records: `0|map||\n1|${kind}|key|${value}\n` };
  }
  if (['long-key', 'long-plain', 'escapes', 'spaces', 'comment'].includes(shape)) {
    const key = shape === 'long-key' ? `key_${'x$./-'.repeat(size * 4)}` : 'key';
    const scalar = shape === 'long-plain' ? `a${'b:c#d|e'.repeat(size * 4)}`
      : shape === 'escapes' ? `"${'\\"\\\\'.repeat(size * 8)}"`
        : shape === 'spaces' ? `a${' '.repeat(size * 32)}b` : 'value';
    // A quadratic trim (BusyBox awk substr loops) exceeds the 15 s guard at the full size.
    const tail = shape === 'comment' ? `${' '.repeat(size * 256)}# ${'#'.repeat(size * 16)}` : '';
    return { yaml: `${key}: ${scalar}${tail}\n`, records: `0|map||\n1|scalar|${key}|${scalar}\n` };
  }
  // Repeated child keys test mapping identity without growing path strings.
  let yaml = Array.from({ length: size }, (_, i) => `key_${i}:\n  items:\n    - "value"\n    - {}\n`).join('');
  let records = '0|map||\n' + Array.from({ length: size }, (_, i) =>
    `1|map|key_${i}|\n2|seq|items|\n3|scalar||"value"\n3|map||\n`).join('');
  if (shape === 'late-duplicate') { yaml += 'key_0: x\n'; records += '1|scalar|key_0|x\n'; }
  if (shape === 'late-invalid') { yaml += 'bad: "\0"\n'; records += '1|scalar|bad|"\0"\n'; }
  return { yaml, records };
}

// One shape per distinct cost.
const shapes = {
  B: ['nested', 'long-key', 'quoted-key', 'escapes', 'quoted-long', 'utf8', 'typed-escapes', 'typed-controls',
    'typed-utf8', 'spaces', 'comment', 'late-invalid'],
  M: ['many', 'late-duplicate'],
};
// The comment shape guards the awk trim (1 MiB at full size), so it runs only
// where that code lives: the shell library's validate. The comment shape, json
// and the #30 shapes, the costliest shell workloads, run only under dash among
// the shells: their cost is in od, awk and sort, which every shell runs the
// same way. utf8 measures the core's character scans; typed-utf8 adds only the
// typed write check and JSON export, so it runs generate and json.
const shells = ['dash', 'bash', 'zsh'];
const dashOnly = ['quoted-key', 'quoted-long', 'utf8', 'typed-utf8', 'typed-controls'];
const measured = (target, shape, operation) => {
  if (shape === 'comment') return operation === 'validate' && target.name === 'dash';
  if (shape === 'typed-utf8' && !['generate', 'json'].includes(operation)) return false;
  if (target.name === 'dash' || !shells.includes(target.name)) return true;
  return operation !== 'json' && !dashOnly.includes(shape);
};
// Each target gets its own hang guard; under BusyBox utilities, a shell
// target took about 100 s of it.
const started = performance.now();
// The whole run has a budget too, so the deep job fits its timeout.
const withinRun = budgetCheck(`benchmark${distribution ? ' --distribution' : ''} run`, deepBudget.benchmarkRunMs);
let count = 0;
try {
  for (const target of targets) {
    const withinTarget = budgetCheck(`${target.name} benchmark target`, 150_000);
    for (const profile of ['B', 'M']) for (const shape of shapes[profile]) {
      for (const size of sizes) {
        const { yaml, records } = workload(profile, shape, size);
        for (const operation of ['validate', 'parse', 'generate', 'json']) {
          if (operation === 'json' && !['nested', 'many', 'long-key', 'quoted-key', 'escapes', 'typed-controls',
            'typed-utf8'].includes(shape)) continue;
          if (!measured(target, shape, operation)) continue;
          const text = operation === 'generate' ? records : yaml;
          writeFileSync(input, text);
          const samples = [];
          for (let sample = 0; sample < (full ? 3 : 1); sample++) {
            withinTarget();
            withinRun();
            const [command, ...args] = target.args(profile, operation, shape);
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
  }
  console.error(`PASS: ${distribution ? 'standalone' : 'src'} ${count} bounded workload measurements; ${((performance.now() - started) / 1000).toFixed(1)}s`);
} finally {
  rmSync(directory, { recursive: true, force: true });
  for (const copy of Object.values(isolated ?? {})) copy.close();
}
