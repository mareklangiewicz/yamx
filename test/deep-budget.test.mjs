import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parse } from 'yaml';
import { deepBudget } from '../scripts/deep-budget.mjs';
import { deepSteps, plan } from '../scripts/deep-plan.mjs';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const script = read('scripts/container-check.sh');
const deep = parse(read('.github/workflows/test.yml')).jobs.deep;
const steps = deepSteps();

// CI runs each deep step as its own job of a matrix the plan job computes, so
// a push (no dispatch inputs) must plan every step, or one would silently
// never run.
test('the deep plan runs every step of container-check.sh unless a dispatch narrows it', () => {
  assert.ok(steps.length, 'container-check.sh lists its deep steps');
  for (const step of steps) assert.match(script, new RegExp(`^    ${step}\\) `, 'm'), `container-check.sh runs ${step}`);
  assert.equal(deep.strategy.matrix.step, '${{ fromJSON(needs.plan.outputs.steps) }}');
  assert.deepEqual(plan(''), steps);
  assert.deepEqual(plan(' benchmark  mutation-js '), ['mutation-js', 'benchmark'], 'in script order');
  assert.deepEqual(plan('none'), []);
  assert.throws(() => plan('mutation-fish'), /unknown deep step: mutation-fish/);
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
