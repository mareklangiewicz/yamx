import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parse } from 'yaml';
import { deepBudget } from '../scripts/deep-budget.mjs';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const script = read('scripts/container-check.sh');
const steps = script.match(/^deep_steps='([a-z0-9 -]+)'$/m)?.[1].split(' ') ?? [];
const deep = parse(read('.github/workflows/test.yml')).jobs.deep;

// CI runs each deep step as its own job, so a step missing from the matrix
// would silently never run, and a matrix entry without a step would fail.
test('the deep matrix lists exactly the deep steps of container-check.sh', () => {
  assert.ok(steps.length, 'container-check.sh lists its deep steps');
  for (const step of steps) assert.match(script, new RegExp(`^    ${step}\\) `, 'm'), `container-check.sh runs ${step}`);
  assert.deepEqual(deep.strategy.matrix.step, steps);
});

// A raised budget or a slower setup fails here instead of as a CI timeout.
test('each deep step fits its job timeout-minutes', () => {
  for (const step of steps) {
    const run = step.startsWith('mutation-') ? deepBudget.mutationRunMs : deepBudget.benchmarkRunMs;
    const total = deepBudget.setupMs + run;
    assert.ok(total <= deep['timeout-minutes'] * 60_000,
      `${step}: budgets sum to ${total / 60_000} min, above the job's ${deep['timeout-minutes']}`);
  }
});
