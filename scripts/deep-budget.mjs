// Time budgets for the CI deep job (scripts/container-check.sh --deep). Each
// driver run enforces its own budget, and test/deep-budget.test.mjs checks that
// the runs below fit the job's timeout-minutes, so adding a workload or a
// mutant fails fast instead of timing out the job.
// Measured on CI at 6b82e51: mutation runs 143 s (dash, with JS) and 80 s
// (bash, zsh); benchmark runs 223 s each; image build and setup under 10 s.
export const deepBudget = {
  mutationRunMs: 300_000,
  mutationRuns: 3,
  benchmarkRunMs: 300_000,
  benchmarkRuns: 2,
  // Image build, apk install and checkout copy, with an uncached image.
  setupMs: 180_000,
};

// Throws once a run has used up its budget; drivers call it between steps.
export function budgetCheck(label, budgetMs) {
  const started = performance.now();
  return () => {
    const elapsed = performance.now() - started;
    if (elapsed > budgetMs)
      throw new Error(`${label}: deep budget of ${budgetMs / 1000} s exceeded; see scripts/deep-budget.mjs`);
  };
}
