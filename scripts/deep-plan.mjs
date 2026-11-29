// The deep steps a Quality run makes: every step of container-check.sh, or
// the ones a manual dispatch names (docs/quality.md#deeper-loops).
//   STEPS='mutation-js benchmark' node scripts/deep-plan.mjs
// prints steps=["mutation-js","benchmark"] for $GITHUB_OUTPUT. Empty STEPS
// means every step, and `none` means no deep step.
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

// container-check.sh is the one list of steps; CI and the tests read it here.
export function deepSteps() {
  const script = readFileSync(new URL('container-check.sh', import.meta.url), 'utf8');
  const list = script.match(/^deep_steps='([a-z0-9 -]+)'$/m);
  if (!list) throw new Error('container-check.sh has no deep_steps list');
  return list[1].split(' ');
}

export function plan(text) {
  const all = deepSteps();
  const words = text.split(/\s+/).filter(Boolean);
  if (!words.length) return all;
  if (words.length === 1 && words[0] === 'none') return [];
  for (const word of words)
    if (!all.includes(word)) throw new Error(`unknown deep step: ${word} (one of: ${all.join(' ')}, or none)`);
  return all.filter(step => words.includes(step));
}

if (process.argv[1] === fileURLToPath(import.meta.url)) console.log(`steps=${JSON.stringify(plan(process.env.STEPS ?? ''))}`);
