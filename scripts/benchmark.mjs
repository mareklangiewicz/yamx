// Scaling workloads for the core (#24), the typed resolver (#25) and JSON
// export (#26): many records, long keys and values, escape and space runs,
// and late failures, for validate, parse, generate and json in every target,
// run through the CLIs. Each workload is a 15 s hang guard; timing alone is
// not a complexity proof (docs/quality.md).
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
const command = (language, run) => (profile, operation, shape) =>
  [...run(join(cli(profile, language), `yamx-cli.${language === 'shell' ? 'sh' : language === 'js' ? 'mjs' : 'lua'}`)),
    '--profile', profile, ...resolver(shape, operation), operation, input];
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
  B: ['nested', 'long-key', 'escapes', 'typed-escapes', 'spaces', 'comment', 'late-invalid'],
  M: ['many', 'late-duplicate'],
};
// The comment shape guards the awk trim (1 MiB at full size), so it runs only
// where that code lives: the shell library's validate. The comment shape and
// json, the costliest shell workloads, run only under dash among the shells:
// their cost is in awk and sort, which every shell runs the same way.
const shells = ['dash', 'bash', 'zsh'];
const measured = (target, shape, operation) => {
  if (shape === 'comment') return operation === 'validate' && target.name === 'dash';
  return operation !== 'json' || target.name === 'dash' || !shells.includes(target.name);
};
// Each target gets its own hang guard; under BusyBox utilities, a shell
// target took about 100 s of it.
const budget = 150000;
const started = performance.now();
// The whole run has a budget too, so the deep job fits its timeout.
const withinRun = budgetCheck(`benchmark${distribution ? ' --distribution' : ''}`, deepBudget.benchmarkRunMs);
let count = 0;
try {
  for (const target of targets) {
    const targetStarted = performance.now();
    for (const profile of ['B', 'M']) for (const shape of shapes[profile]) {
      for (const size of sizes) {
        const { yaml, records } = workload(profile, shape, size);
        for (const operation of ['validate', 'parse', 'generate', 'json']) {
          if (operation === 'json' && !['nested', 'many', 'long-key', 'escapes'].includes(shape)) continue;
          if (!measured(target, shape, operation)) continue;
          const text = operation === 'generate' ? records : yaml;
          writeFileSync(input, text);
          const samples = [];
          for (let sample = 0; sample < (full ? 3 : 1); sample++) {
            if (performance.now() - targetStarted > budget) throw new Error(`${target.name}: benchmark time budget exceeded`);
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
