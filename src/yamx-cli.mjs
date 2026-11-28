// YAMX CLI (#21) over the core and add-ons beside this file, for Node 24+:
//   node yamx-cli.mjs [--profile M|B] [--resolver raw|typed|PATH] [--sep C] validate|parse|generate|json FILE|-
// The same flags and records as yamx-cli.sh and yamx-cli.lua. Records are
// `depth SEP kind SEP key SEP value`, in preorder, with the value last.
// - parse without a resolver prints raw `scalar` records; typed and a user
//   resolver print str, int, bool and null records.
// - validate with a resolver also resolves every scalar.
// - generate reads records; json reads a document. Both require --resolver.
// A PATH (any value containing /) is an ES module exporting fromScalar and
// toScalar; its values must be what typed records hold.
// Exit status: 0 success, 1 invalid data, 2 usage, I/O or resolver failure.
import { readFileSync, statSync, writeSync } from 'node:fs';
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { generate, isKey, parse, raw, reject, validate, YamxError } from './yamx.mjs';
import * as typed from './yamx-typed.mjs';
import { toJSON } from './yamx-json.mjs';

const usage = message => {
  console.error('usage: node yamx-cli.mjs [--profile M|B] [--resolver raw|typed|PATH] [--sep C] validate|parse|generate|json FILE|-');
  if (message) console.error(message);
  process.exit(2);
};
const args = process.argv.slice(2);
const options = { '--profile': 'B', '--resolver': undefined, '--sep': '|' };
while (args.length > 2 && Object.hasOwn(options, args[0])) options[args.shift()] = args.shift();
const [operation, file, ...extra] = args;
const { '--profile': profile, '--resolver': resolverName, '--sep': sep } = options;
if (!file || extra.length || !['validate', 'parse', 'generate', 'json'].includes(operation)) usage();
if (!['M', 'B'].includes(profile)) usage(`unknown profile: ${profile}`);
// TAB, or one printable character that can never occur in a depth, kind or key.
if (sep !== '\t' && (!/^[!-~]$/.test(sep) || /[A-Za-z0-9_$./-]/.test(sep))) usage('unsupported separator');
if ((operation === 'generate' || operation === 'json') && resolverName === undefined)
  usage(`${operation} requires --resolver`);
if (resolverName !== undefined && !['raw', 'typed'].includes(resolverName) && !resolverName.includes('/'))
  usage(`unknown resolver: ${resolverName}`);

const ioError = message => { console.error(`E_IO: ${message}`); process.exit(2); };
const fail = (code, line, message) => { throw new YamxError(code, line, message); };

// What a typed record can hold; a user resolver's values are checked against it.
function checkValue(value) {
  if (typeof value === 'string') {
    if (/[^\x20-\x7e]/.test(value)) reject('E_STRING', 'record strings are printable ASCII only');
  } else if (typeof value === 'number') {
    if (!Number.isSafeInteger(value)) reject('E_RANGE', 'record integers are within +-(2^53-1)');
  } else if (typeof value !== 'boolean' && value !== null)
    reject('E_VALUE', 'records hold strings, integers, booleans and null');
  return value;
}
async function loadResolver(name) {
  if (name === undefined || name === 'raw') return raw;
  if (name === 'typed') return typed;
  let module;
  try { module = await import(pathToFileURL(resolve(name)).href); }
  catch { ioError('expected a loadable resolver module'); }
  if (typeof module.fromScalar !== 'function' || typeof module.toScalar !== 'function')
    ioError('a resolver module exports fromScalar and toScalar');
  return { fromScalar: scalar => checkValue(module.fromScalar(scalar)), toScalar: module.toScalar };
}

// Leaf records as values. Raw reads only scalar records; every other resolver
// reads the typed kinds. Any other kind is rejected, as the shell resolvers do.
function leaf(kind, text, line, isRaw) {
  if (isRaw) return kind === 'scalar' ? text : fail('E_VALUE', line, 'the raw resolver writes only scalar records');
  if (kind === 'str') return text;
  if (kind === 'int') {
    if (!/^(0|-?[1-9][0-9]*|-0)$/.test(text)) fail('E_VALUE', line, 'expected a decimal integer');
    // The digits are checked before conversion, as the shell typed resolver does.
    const digits = text.replace(/^-/, '');
    if (digits.length > 16 || (digits.length === 16 && digits > '9007199254740991'))
      fail('E_RANGE', line, 'integers are limited to +-(2^53-1)');
    return text === '-0' ? 0 : Number(text); // the value 0, as in every writer
  }
  if (kind === 'bool') return text === 'true' || text === 'false' ? text === 'true' : fail('E_VALUE', line, 'expected true or false');
  if (kind === 'null') return text === '' ? null : fail('E_VALUE', line, 'a null record has an empty value');
  return fail('E_VALUE', line, 'typed records are str, int, bool or null');
}

// Records to a tree, with the shell library's record checks and codes. The
// core's generate then numbers nodes in preorder, which equals record lines.
function readRecords(text, isRaw) {
  if (!text) fail('E_EMPTY', 1, 'expected a collection');
  let line = 1;
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code === 10) line++;
    else if ((code < 32 || code > 126) && !(code === 9 && sep === '\t')) fail('E_CHARACTER', line, 'unsupported byte');
  }
  if (!text.endsWith('\n')) fail('E_NEWLINE', line, 'expected a final LF');
  const stack = [];
  const records = text.slice(0, -1).split('\n');
  for (let index = 0; index < records.length; index++) {
    const line = index + 1;
    const fields = [];
    let rest = records[index];
    for (let f = 0; f < 3; f++) {
      const at = rest.indexOf(sep);
      if (at < 0) fail('E_SYNTAX', line, 'expected depth SEP kind SEP key SEP value');
      fields.push(rest.slice(0, at));
      rest = rest.slice(at + 1);
    }
    const [depthText, kind, key] = fields;
    if (!/^(0|[1-9][0-9]*)$/.test(depthText)) fail('E_SYNTAX', line, 'expected a decimal depth');
    if (depthText.length > 2 || Number(depthText) > 32) fail('E_DEPTH', line, 'maximum depth is 32');
    const depth = Number(depthText);
    if (!kind) fail('E_SYNTAX', line, 'expected a record kind');
    const container = kind === 'map' || kind === 'seq';
    if (line === 1) {
      if (depth !== 0 || !container || key !== '') fail('E_SYNTAX', line, 'expected one root collection');
      if (profile === 'M' && kind !== 'map') fail('E_SYNTAX', line, 'the YAM(M) root is a map');
    } else {
      const parent = depth ? stack[depth - 1] : undefined;
      if (!(parent instanceof Map || Array.isArray(parent))) fail('E_SYNTAX', line, 'missing parent collection');
      if (parent instanceof Map) {
        if (!isKey(key)) fail('E_KEY', line, 'unsupported key');
        if (parent.has(key)) fail('E_DUPLICATE', line, 'duplicate mapping key');
      } else if (key !== '') fail('E_KEY', line, 'sequence items have no key');
      if (profile === 'M' && container) fail('E_SYNTAX', line, 'YAM(M) values are scalars');
    }
    if (container && rest !== '') fail('E_SYNTAX', line, 'expected an empty value');
    const node = kind === 'map' ? new Map() : kind === 'seq' ? [] : leaf(kind, rest, line, isRaw);
    if (depth) {
      const parent = stack[depth - 1];
      if (parent instanceof Map) parent.set(key, node);
      else parent.push(node);
    }
    stack.length = depth;
    stack[depth] = container ? node : undefined;
  }
  return stack[0];
}

// Parse results as records; values are what typed records hold.
function writeRecords(root, isRaw) {
  const out = [];
  (function visit(node, depth, key) {
    const kind = node instanceof Map ? 'map' : Array.isArray(node) ? 'seq'
      : isRaw ? 'scalar' : node === null ? 'null' : { string: 'str', number: 'int', boolean: 'bool' }[typeof node];
    const value = kind === 'map' || kind === 'seq' || kind === 'null' ? '' : String(node);
    out.push(`${depth}${sep}${kind}${sep}${key}${sep}${value}\n`);
    if (kind === 'map') for (const [k, child] of node) visit(child, depth + 1, k);
    if (kind === 'seq') for (const child of node) visit(child, depth + 1, '');
  })(root, 0, '');
  return out.join('');
}

const resolver = await loadResolver(resolverName);
const isRaw = resolver === raw;
// Raw parse needs no hook: the untyped view is the raw values.
const fromScalar = isRaw ? undefined : resolver.fromScalar;
let text;
try {
  // latin1 keeps every input byte for the ASCII checks, including invalid UTF-8.
  if (file === '-') text = readFileSync(0).toString('latin1');
  else if (!statSync(file).isFile()) throw new Error('not a regular file');
  else text = readFileSync(file).toString('latin1');
} catch { ioError(file === '-' ? 'cannot read standard input' : 'expected a readable regular file or -'); }
let output = '';
try {
  if (operation === 'validate') validate(text, fromScalar, profile);
  else if (operation === 'parse') output = writeRecords(parse(text, fromScalar, profile), isRaw);
  else if (operation === 'json') output = toJSON(parse(text, fromScalar, profile));
  else output = generate(readRecords(text, isRaw), resolver.toScalar, profile);
} catch (error) {
  // Anything but a document error is a failure, such as a crashing resolver.
  console.error(error instanceof YamxError ? error.message : `E_IO: ${error?.stack ?? error}`);
  process.exit(error instanceof YamxError ? 1 : 2);
}
// Synchronous writes make output errors part of the exit status; nothing is
// written before the whole input has been checked.
try {
  const bytes = Buffer.from(output, 'latin1');
  for (let offset = 0; offset < bytes.length;) offset += writeSync(1, bytes, offset, bytes.length - offset);
} catch { ioError('cannot write output'); }
