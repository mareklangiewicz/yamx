// The jobs a Quality run makes: every light job and every step of
// container-check.sh, or the ones a manual dispatch names
// (docs/quality.md#deeper-loops).
//   JOBS='fast mutation-js' node scripts/ci-plan.mjs
// prints jobs=["fast"] and steps=["mutation-js"] for $GITHUB_OUTPUT: the
// light jobs to run and the deep steps for the matrix. Empty JOBS means all.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

// The workflow's jobs outside the deep matrix, in its order;
// test/deep-budget.test.mjs checks that each one asks the plan.
export const lightJobs = ['fast', 'browser', 'alpine'];

// container-check.sh is the one list of steps; CI and the tests read it here.
export function deepSteps() {
  const script = readFileSync(new URL('container-check.sh', import.meta.url), 'utf8');
  const list = script.match(/^deep_steps='([a-z0-9 -]+)'$/m);
  if (!list) throw new Error('container-check.sh has no deep_steps list');
  return list[1].split(' ');
}

export function plan(text) {
  const steps = deepSteps();
  const all = [...lightJobs, ...steps];
  const words = text.split(/\s+/).filter(Boolean);
  for (const word of words)
    if (!all.includes(word)) throw new Error(`unknown job: ${word} (one of: ${all.join(' ')})`);
  const picked = name => !words.length || words.includes(name);
  return { jobs: lightJobs.filter(picked), steps: steps.filter(picked) };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { jobs, steps } = plan(process.env.JOBS ?? '');
  console.log(`jobs=${JSON.stringify(jobs)}\nsteps=${JSON.stringify(steps)}`);
}
