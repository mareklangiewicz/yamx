// Per-run budgets for the CI deep steps; see docs/quality.md#deeper-loops.
// CI measured about 136-249 s per mutation run (JS mutants then included in
// the dash run) and 206 s per benchmark run (run 46249960623).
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
