// PROTOTYPE, throwaway: time the pure-shell core (prototype/yamx-cli.sh)
// against the awk core (src/yamx-cli.sh) on the B shapes of
// scripts/benchmark.mjs, and check that both print the same records.
//   node prototype/bench.mjs [ASH_PATH] > results.jsonl
// One sample per run, 60 s guard. late-invalid is skipped: it feeds a NUL,
// which the pure-shell core leaves to a documented precondition (Q17).
import { spawnSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const ash = process.argv[2] ?? 'ash';
const shells = { dash: 'dash', bash: 'bash', zsh: 'zsh', ash };
const sizes = [250, 1000, 4000];
const dir = mkdtempSync(join(tmpdir(), 'yamx-proto-bench-'));
const input = join(dir, 'input.yaml');

// The B shapes of scripts/benchmark.mjs, copied (it does not export them).
function yaml(shape, size) {
  if (shape === 'typed-escapes') return `key: "${'\\"\\\\'.repeat(size * 8)}"\n`;
  if (shape === 'typed-controls') return `key: "${'a\\nb\\tc\\r'.repeat(size * 8)}"\n`;
  if (shape === 'typed-utf8' || shape === 'utf8') return `key: "${'zażółć ✓ 𝄞 '.repeat(size * 8)}"\n`;
  if (shape === 'quoted-key') return `"k${'a #b: c'.repeat(size * 4)}": value\n`;
  if (shape === 'long-key') return `key_${'x$./-'.repeat(size * 4)}: value\n`;
  if (shape === 'long-plain') return `key: a${'b:c#d|e'.repeat(size * 4)}\n`;
  if (shape === 'escapes') return `key: "${'\\"\\\\'.repeat(size * 8)}"\n`;
  if (shape === 'quoted-long') return `key: "${'x #y: z '.repeat(size * 32)}"\n`;
  if (shape === 'spaces') return `key: a${' '.repeat(size * 32)}b\n`;
  if (shape === 'comment') return `key: value${' '.repeat(size * 256)}# ${'#'.repeat(size * 16)}\n`;
  return Array.from({ length: size }, (_, i) => `key_${i}:\n  items:\n    - "value"\n    - {}\n`).join('');
}
const shapes = (process.env.SHAPES?.split(' ') ?? null) ?? ['nested', 'long-key', 'quoted-key', 'long-plain', 'escapes', 'quoted-long', 'utf8', 'spaces',
  'comment', 'typed-escapes', 'typed-controls', 'typed-utf8'];
const args = (shape) => [...(shape.startsWith('typed-') ? ['--resolver', 'typed'] : []),
  ...(shape === 'typed-controls' ? ['--rs', '\x1e'] : []), 'parse', input];

try {
  for (const shape of shapes) for (const size of sizes) {
    const text = yaml(shape, size);
    writeFileSync(input, text);
    for (const [name, shell] of Object.entries(shells)) {
      const row = { shape, size, bytes: Buffer.byteLength(text), shell: name };
      const outputs = {};
      for (const core of ['awk', 'pure']) {
        const cli = join(root, core === 'awk' ? 'src' : 'prototype', 'yamx-cli.sh');
        const before = performance.now();
        const r = spawnSync(shell, [cli, ...args(shape)], { timeout: 60_000, maxBuffer: 1 << 28 });
        row[`${core}Ms`] = r.error || r.signal ? null : Math.round(performance.now() - before);
        row[`${core}Exit`] = r.status;
        outputs[core] = r.stdout?.toString('latin1');
      }
      row.same = outputs.awk === outputs.pure;
      console.log(JSON.stringify(row));
    }
  }
} finally { rmSync(dir, { recursive: true, force: true }); }
