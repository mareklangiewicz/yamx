// Test harness only (the CLIs come with #27): drives src/next/yamx.mjs with
// the shell library's operations, so one ShellSpec suite covers all three
// languages. Records use the default `|` separator.
//   node spec/next/driver.mjs [--profile M|B] validate|parse|generate FILE
import { readFileSync } from 'node:fs';
import { parse, validate, generate, raw, YamxError } from '../../src/next/yamx.mjs';

const args = process.argv.slice(2);
const profile = args[0] === '--profile' ? args.splice(0, 2)[1] : 'B';
const [operation, file] = args;
const text = readFileSync(file, 'latin1');

function records(root) {
  const out = [];
  (function visit(node, depth, key) {
    const kind = node instanceof Map ? 'map' : Array.isArray(node) ? 'seq' : 'scalar';
    out.push(`${depth}|${kind}|${key}|${kind === 'scalar' ? node : ''}\n`);
    if (kind === 'map') for (const [k, child] of node) visit(child, depth + 1, k);
    if (kind === 'seq') for (const child of node) visit(child, depth + 1, '');
  })(root, 0, '');
  return out.join('');
}
// Well-formed records only; record-level checks are the shell library's.
// Kinds other than map, seq and scalar become objects, which raw rejects.
function tree(text) {
  const stack = [];
  for (const record of text.slice(0, -1).split('\n')) {
    const fields = [];
    let rest = record;
    for (let i = 0; i < 3; i++) {
      const at = rest.indexOf('|');
      fields.push(rest.slice(0, at));
      rest = rest.slice(at + 1);
    }
    const [depth, kind, key] = [Number(fields[0]), fields[1], fields[2]];
    const node = kind === 'map' ? new Map() : kind === 'seq' ? [] : kind === 'scalar' ? rest : { kind, value: rest };
    if (depth) {
      const parent = stack[depth - 1];
      if (parent instanceof Map) parent.set(key, node);
      else parent.push(node);
    }
    stack[depth] = node;
  }
  return stack[0];
}

try {
  if (operation === 'validate') validate(text, undefined, profile);
  else if (operation === 'parse') process.stdout.write(records(parse(text, undefined, profile)));
  else if (operation === 'generate') process.stdout.write(generate(tree(text), raw.toScalar, profile));
  else throw new Error(`unknown operation: ${operation}`);
} catch (error) {
  if (!(error instanceof YamxError)) throw error;
  process.stderr.write(`${error.message}\n`);
  process.exitCode = 1;
}
