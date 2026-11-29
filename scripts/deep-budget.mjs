// Per-run budgets for the CI deep steps; see docs/quality.md#deeper-loops.
// CI measured about 136-249 s per mutation run (JS mutants then included in
// the dash run) and 206 s per benchmark run (run 46249960623). Benchmark runs
// later took up to 226.6 s, and the dash target of a distribution run about
// 109-131 s; slow runners took 1.7-2 times as long on the same code, up to
// about 225 s for that target and 377 s for the run (runs 46266369519 and
// 46275319833). The benchmark budgets leave about 1.6 times those slow highs;
// GitHub allows a job six hours, so headroom costs nothing.
export const deepBudget = {
  mutationRunMs: 300_000,
  benchmarkRunMs: 600_000,
  // Each target of a benchmark run (a shell, Node or a Lua).
  benchmarkTargetMs: 360_000,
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
