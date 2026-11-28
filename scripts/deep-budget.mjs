// Per-run budgets for the CI deep job; see docs/quality.md#deeper-loops.
// CI measured 80-143 s per mutation run and 132-223 s per benchmark run.
export const deepBudget = {
  mutationRunMs: 300_000,
  benchmarkRunMs: 300_000,
  // Image build, apk install and checkout copy, with an uncached image.
  setupMs: 180_000,
};

// Returns a check that throws once `label` has run longer than budgetMs;
// drivers call it between steps.
export function budgetCheck(label, budgetMs) {
  const started = performance.now();
  return () => {
    if (performance.now() - started > budgetMs) throw new Error(`${label}: time budget of ${budgetMs / 1000} s exceeded`);
  };
}
