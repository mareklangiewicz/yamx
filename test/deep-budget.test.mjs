import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parse } from 'yaml';
import { deepBudget } from '../scripts/deep-budget.mjs';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

// Counts the driver runs container-check.sh --deep makes, so a new run or a
// raised budget fails here instead of as a CI timeout.
test('the deep job runs fit its timeout-minutes', () => {
  const deep = read('scripts/container-check.sh').match(/--deep\)\n([\s\S]*?)\n\s*;;/)?.[1];
  assert.ok(deep, 'container-check.sh has a --deep branch');
  const shells = deep.match(/for shell in ([a-z0-9 ]+); do/)?.[1].split(' ') ?? [];
  assert.ok(shells.length, 'mutation.mjs runs once per shell of the --deep loop');
  assert.equal((deep.match(/scripts\/mutation\.mjs/g) ?? []).length, 1, 'mutation.mjs runs only inside the shell loop');
  const benchmarks = (deep.match(/scripts\/benchmark\.mjs/g) ?? []).length;

  const minutes = parse(read('.github/workflows/test.yml')).jobs.deep['timeout-minutes'];
  const total = deepBudget.setupMs + shells.length * deepBudget.mutationRunMs + benchmarks * deepBudget.benchmarkRunMs;
  assert.ok(total <= minutes * 60_000, `budgets sum to ${total / 60_000} min, above the deep job's ${minutes}`);
});
