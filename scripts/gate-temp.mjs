import { mkdtempSync, readdirSync, rmSync } from 'node:fs';
import { join } from 'node:path';

// The gate's private temporary directory. A gate killed by a signal, a
// timeout or the OOM killer never reaches its cleanup, so each directory
// carries its gate's PID and every new gate first removes those whose gate no
// longer runs. Live gates keep theirs, so concurrent gates stay safe.
export function gateTemporary(base) {
  for (const name of readdirSync(base)) {
    const pid = /^yamx-check-(\d+)-/.exec(name)?.[1];
    if (!pid) continue;
    try { process.kill(Number(pid), 0); } catch (error) {
      if (error.code === 'ESRCH') rmSync(join(base, name), { recursive: true, force: true });
    }
  }
  return mkdtempSync(join(base, `yamx-check-${process.pid}-`));
}
