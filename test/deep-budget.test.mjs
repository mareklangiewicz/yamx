import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { parse } from 'yaml';
import { budgetCheck, deepBudget } from '../scripts/deep-budget.mjs';
import { deepSteps, lightJobs, plan } from '../scripts/ci-plan.mjs';

const read = path => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');
const script = read('scripts/container-check.sh');
const workflow = parse(read('.github/workflows/test.yml')).jobs;
const deep = workflow.deep;
const steps = deepSteps();

// Every job but the plan runs only when the plan names it, so a push (no
// dispatch inputs) must plan every job and deep step, or one would silently
// never run.
test('the plan runs every job and deep step unless a dispatch narrows it', () => {
  assert.ok(steps.length, 'container-check.sh lists its deep steps');
  for (const step of steps) assert.match(script, new RegExp(`^    ${step}\\) `, 'm'), `container-check.sh runs ${step}`);
  assert.equal(deep.strategy.matrix.step, '${{ fromJSON(needs.plan.outputs.steps) }}');
  assert.deepEqual(Object.keys(workflow), [...lightJobs, 'plan', 'deep'], 'the plan knows every job');
  for (const job of lightJobs) {
    assert.equal(workflow[job].needs, 'plan', `${job} waits for the plan`);
    assert.equal(workflow[job].if, `contains(fromJSON(needs.plan.outputs.jobs), '${job}')`, `${job} runs when planned`);
  }
  assert.deepEqual(plan(''), { jobs: lightJobs, steps });
  assert.deepEqual(plan(' benchmark  mutation-js '), { jobs: [], steps: ['mutation-js', 'benchmark'] }, 'in script order');
  assert.deepEqual(plan('alpine fast'), { jobs: ['fast', 'alpine'], steps: [] });
  assert.throws(() => plan('mutation-fish'), /unknown job: mutation-fish/);
  assert.throws(() => plan('none'), /unknown job: none/, 'the old way to skip every deep step');
});

// A raised budget or a slower setup fails here instead of as a CI timeout.
test('each deep step fits its job timeout-minutes', () => {
  for (const step of steps) {
    const run = step.startsWith('mutation-') ? deepBudget.mutationRunMs : deepBudget.benchmarkRunMs;
    const total = deepBudget.setupMs + run;
    assert.ok(total <= deep['timeout-minutes'] * 60_000,
      `${step}: budgets sum to ${total / 60_000} min, above the job's ${deep['timeout-minutes']}`);
  }
  assert.ok(deepBudget.benchmarkTargetMs <= deepBudget.benchmarkRunMs, 'a benchmark target fits its run');
});

// A run reports how much of each budget it used, so headroom is visible
// before a slow runner overruns it; past three quarters it is a CI warning.
test('a budget reports its use, as a GitHub warning past three quarters', () => {
  let now = 0;
  const lines = [];
  const use = ms => {
    now = 0;
    const check = budgetCheck('dash benchmark target', 200_000, () => now, line => lines.push(line));
    now = ms;
    check();
    check.report();
  };
  use(150_000);
  use(150_001);
  assert.deepEqual(lines, [
    'dash benchmark target: 150.0 s of the 200 s budget (75%)',
    '::warning::dash benchmark target: 150.0 s of the 200 s budget (75%)',
  ]);
  now = 0;
  const check = budgetCheck('run', 1000, () => now, () => {});
  now = 1001;
  assert.throws(check, /run: time budget of 1 s exceeded/);
});
