// Test harness only (the CLIs come with #27): drives src/next/yamx.mjs with
// the shell library's operations, so one ShellSpec suite covers all three
// languages. Records use the default `|` separator; typed values become the
// shell typed resolver's records (str, int, bool and null). json reads
// records of every kind, as yamx_json does.
//   node spec/next/driver.mjs [--profile M|B] [--resolver typed] validate|parse|generate|json FILE
import { readFileSync } from 'node:fs';
import { parse, validate, generate, raw, YamxError } from '../../src/next/yamx.mjs';
import * as typed from '../../src/next/yamx-typed.mjs';
import { toJSON } from '../../src/next/yamx-json.mjs';

const args = process.argv.slice(2);
const options = { '--profile': 'B', '--resolver': 'raw' };
while (args[0] in options) options[args.shift()] = args.shift();
const profile = options['--profile'];
const resolver = options['--resolver'] === 'typed' ? typed : raw;
const fromScalar = resolver === raw ? undefined : resolver.fromScalar;
const [operation, file] = args;
const text = readFileSync(file, 'latin1');

const leafKind = value => resolver === raw ? 'scalar'
  : value === null ? 'null' : { string: 'str', number: 'int', boolean: 'bool' }[typeof value];
// Leaf records as JS values. Kinds the operation does not read become
// objects, which every resolver and toJSON reject.
const decoders = { scalar: text => text, str: text => text, int: Number, bool: text => text === 'true', null: () => null };
const kinds = operation === 'json' ? Object.keys(decoders) : resolver === raw ? ['scalar'] : ['str', 'int', 'bool', 'null'];
const leaf = (kind, text) => kinds.includes(kind) ? decoders[kind](text) : { kind, value: text };
function records(root) {
  const out = [];
  (function visit(node, depth, key) {
    const kind = node instanceof Map ? 'map' : Array.isArray(node) ? 'seq' : leafKind(node);
    out.push(`${depth}|${kind}|${key}|${kind === 'map' || kind === 'seq' || node === null ? '' : node}\n`);
    if (kind === 'map') for (const [k, child] of node) visit(child, depth + 1, k);
    if (kind === 'seq') for (const child of node) visit(child, depth + 1, '');
  })(root, 0, '');
  return out.join('');
}
// Well-formed records only; record-level checks are the shell library's.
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
    const node = kind === 'map' ? new Map() : kind === 'seq' ? [] : leaf(kind, rest);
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
  if (operation === 'validate') validate(text, fromScalar, profile);
  else if (operation === 'parse') process.stdout.write(records(parse(text, fromScalar, profile)));
  else if (operation === 'json') process.stdout.write(toJSON(tree(text)));
  else if (operation === 'generate') process.stdout.write(generate(tree(text), resolver.toScalar, profile));
  else throw new Error(`unknown operation: ${operation}`);
} catch (error) {
  if (!(error instanceof YamxError)) throw error;
  process.stderr.write(`${error.message}\n`);
  process.exitCode = 1;
}
