// Which gate environment this is. YAMX_GATE=alpine is the Alpine gate
// (scripts/container-check.sh): BusyBox ash is a target, while lint and mawk
// run only in the host gate and the fast CI job.
export function alpineGate(env) {
  if (env.YAMX_BUSYBOX !== undefined) throw new Error('YAMX_BUSYBOX was renamed; set YAMX_GATE=alpine');
  if (env.YAMX_GATE !== undefined && env.YAMX_GATE !== 'alpine') throw new Error(`unknown YAMX_GATE=${env.YAMX_GATE}; expected alpine`);
  return env.YAMX_GATE === 'alpine';
}
