// Per-run budgets for the CI deep steps; see docs/quality.md#deeper-loops.
// CI measured about 136-249 s per mutation run (JS mutants then included in
// the dash run) and 206 s per benchmark run (run 46249960623). Benchmark runs
// later took up to 226.6 s, and the dash target of a distribution run about
// 109-131 s; slow runners took 1.7-2 times as long on the same code, up to
// about 225 s for that target and 377 s for the run (runs 46266369519 and
// 46275319833). The benchmark budgets leave about 1.6 times those slow highs;
// GitHub allows a job six hours, so headroom costs nothing. Mutation runs
// used up to 219.1 s of the old 300 s budget on a normal runner (run
// 46278408669), so it becomes 450 s. With the pure-shell core (#31) and the
// shells at a quarter of the benchmark sizes, a benchmark run took 240 s, its
// slowest target (Bash) 82 s, and mutation runs 139-187 s (run 46327922136),
// so the budgets stay.
export const deepBudget = {
  mutationRunMs: 450_000,
  benchmarkRunMs: 600_000,
  // Each target of a benchmark run (a shell, Node or a Lua).
  benchmarkTargetMs: 360_000,
  // Image build, apk install and checkout copy, with an uncached image.
  setupMs: 180_000,
};

// Past this share of a budget, report() is a GitHub warning: the budget needs
// raising or the step less work before a slow runner overruns it.
export const budgetWarnShare = 0.75;

// Returns a check that throws once `label` has run longer than budgetMs;
// drivers call it between steps, and check.report() when `label` is done.
export function budgetCheck(label, budgetMs, now = () => performance.now(), log = console.error) {
  const started = now();
  const check = () => {
    if (now() - started > budgetMs) throw new Error(`${label}: time budget of ${budgetMs / 1000} s exceeded`);
  };
  check.report = () => {
    const ms = now() - started;
    const line = `${label}: ${(ms / 1000).toFixed(1)} s of the ${budgetMs / 1000} s budget (${Math.round(100 * ms / budgetMs)}%)`;
    log(ms > budgetWarnShare * budgetMs ? `::warning::${line}` : line);
  };
  return check;
}
