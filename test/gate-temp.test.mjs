import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { gateTemporary } from '../scripts/gate-temp.mjs';

test('a new gate removes the temporary directories of dead gates only', () => {
  const base = mkdtempSync(join(tmpdir(), 'yamx gate temp '));
  try {
    // A PID that just exited stands for a gate killed before its cleanup.
    const dead = spawnSync(process.execPath, ['-e', 'process.stdout.write(String(process.pid))'], { encoding: 'utf8' }).stdout;
    const killed = join(base, `yamx-check-${dead}-abc`);
    const live = join(base, `yamx-check-${process.ppid}-def`);
    const other = join(base, 'yamx-check-old');
    for (const directory of [killed, live, other]) mkdirSync(join(directory, 'mawk-shim'), { recursive: true });

    const mine = gateTemporary(base);
    assert.equal(existsSync(killed), false, "a dead gate's directory is removed");
    assert.equal(existsSync(live), true, "a running gate's directory is kept");
    assert.equal(existsSync(other), true, 'directories without a PID are not ours to judge');
    assert.match(mine, new RegExp(`yamx-check-${process.pid}-`));
  } finally { rmSync(base, { recursive: true, force: true }); }
});
