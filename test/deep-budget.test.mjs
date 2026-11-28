import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parse } from 'yaml';
import { deepBudget } from '../scripts/deep-budget.mjs';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

// The drivers enforce their own run budgets; this proves the runs that
// container-check.sh makes fit the deep job, so a new driver run or a raised
// budget fails here instead of as a CI timeout.
test('the deep job runs fit its timeout-minutes', () => {
  const deep = read('scripts/container-check.sh').match(/--deep\)\n([\s\S]*?)\n\s*;;/)?.[1];
  assert.ok(deep, 'container-check.sh has a --deep branch');
  const shells = deep.match(/for shell in ([a-z0-9 ]+); do/)?.[1].split(' ');
  assert.equal(shells?.length, deepBudget.mutationRuns, 'one mutation run per shell in the --deep loop');
  assert.equal((deep.match(/scripts\/mutation\.mjs/g) ?? []).length, 1, 'mutation.mjs runs only inside the shell loop');
  assert.equal((deep.match(/scripts\/benchmark\.mjs/g) ?? []).length, deepBudget.benchmarkRuns, 'benchmark runs');

  const minutes = parse(read('.github/workflows/test.yml')).jobs.deep['timeout-minutes'];
  const total = deepBudget.setupMs + deepBudget.mutationRuns * deepBudget.mutationRunMs
    + deepBudget.benchmarkRuns * deepBudget.benchmarkRunMs;
  assert.ok(total <= minutes * 60_000, `budgets sum to ${total / 60_000} min, above the deep job's ${minutes}`);
});
