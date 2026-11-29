// YAMX CLI (#21) over the core and add-ons beside this file, for Node 24+:
//   node yamx-cli.mjs [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C] validate|parse|generate|json FILE|-
// The same flags and records as yamx-cli.sh and yamx-cli.lua. Records are
// `depth SEP kind SEP key SEP value RS`, in preorder, with the value last;
// RS is LF by default.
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
import { generate, isKey, parse, raw, reject, unsupportedCharacter, validate, YamxError } from './yamx.mjs';
import * as typed from './yamx-typed.mjs';
import { toJSON } from './yamx-json.mjs';

const usage = message => {
  console.error('usage: node yamx-cli.mjs [--profile M|B] [--resolver raw|typed|PATH] [--sep C] [--rs C] validate|parse|generate|json FILE|-');
  if (message) console.error(message);
  process.exit(2);
};
const args = process.argv.slice(2);
const options = { '--profile': 'B', '--resolver': undefined, '--sep': '|', '--rs': '\n' };
while (args.length > 2 && Object.hasOwn(options, args[0])) options[args.shift()] = args.shift();
const [operation, file, ...extra] = args;
const { '--profile': profile, '--resolver': resolverName, '--sep': sep, '--rs': rs } = options;
if (!file || extra.length || !['validate', 'parse', 'generate', 'json'].includes(operation)) usage();
if (!['M', 'B'].includes(profile)) usage(`unknown profile: ${profile}`);
// TAB, or one printable character that can never occur in a depth, kind or
// plain key; a quoted key holding it is E_RECORD (#22).
if (sep !== '\t' && (!/^[!-~]$/.test(sep) || /[A-Za-z0-9_$./-]/.test(sep))) usage('unsupported separator');
// LF, or a C0 control byte that no value can hold: not NUL, TAB or CR (#22).
if (!/^[\x01-\x08\x0a-\x0c\x0e-\x1f]$/.test(rs)) usage('unsupported record terminator');
if ((operation === 'generate' || operation === 'json') && resolverName === undefined)
  usage(`${operation} requires --resolver`);
if (resolverName !== undefined && !['raw', 'typed'].includes(resolverName) && !resolverName.includes('/'))
  usage(`unknown resolver: ${resolverName}`);

const ioError = message => { console.error(`E_IO: ${message}`); process.exit(2); };
const fail = (code, line, message) => { throw new YamxError(code, line, message); };

// What a typed record can hold; a user resolver's values are checked against it.
function checkValue(value) {
  if (typeof value === 'string') {
    if (unsupportedCharacter(value, 'string') >= 0)
      reject('E_STRING', 'record strings hold LF, TAB, CR and the characters the core accepts');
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
    if (!typed.isSafeIntegerText(text)) fail('E_RANGE', line, 'integers are limited to +-(2^53-1)');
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
  // Records carry the record characters (#22); the terminator counts as the
  // LF it replaces, and under another terminator LF is value text.
  const lineAt = index => text.slice(0, index).split(rs).length;
  const bad = unsupportedCharacter(rs === '\n' ? text : text.replaceAll(rs, '\n'), 'record', profile);
  if (bad >= 0) fail('E_CHARACTER', lineAt(bad), 'unsupported character');
  if (!text.endsWith(rs)) fail('E_NEWLINE', lineAt(text.length), 'expected a final record terminator');
  const stack = [];
  const records = text.slice(0, -1).split(rs);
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
        if (!isKey(key, profile)) fail('E_KEY', line, 'unsupported key');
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

// The input line of the nth node after the root: each comes from one
// content line, in order (blank and comment lines hold no node).
function nodeLine(text, n) {
  const lines = text.split('\n');
  for (let index = 0; index < lines.length; index++) {
    const body = lines[index].trim();
    if (body && body[0] !== '#' && !--n) return index + 1;
  }
  return lines.length;
}
// Parse results as records; values are what typed records hold. Only a
// quoted key can hold the separator, which would split the record (#22).
function writeRecords(root, isRaw, text) {
  const out = [];
  let count = 0;
  (function visit(node, depth, key) {
    if (depth && key.includes(sep)) fail('E_RECORD', nodeLine(text, count), 'a key holds the --sep byte; choose another --sep');
    count++;
    const kind = node instanceof Map ? 'map' : Array.isArray(node) ? 'seq'
      : isRaw ? 'scalar' : node === null ? 'null' : { string: 'str', number: 'int', boolean: 'bool' }[typeof node];
    const value = kind === 'map' || kind === 'seq' || kind === 'null' ? '' : String(node);
    out.push(`${depth}${sep}${kind}${sep}${key}${sep}${value}${rs}`);
    if (kind === 'map') for (const [k, child] of node) visit(child, depth + 1, k);
    if (kind === 'seq') for (const child of node) visit(child, depth + 1, '');
  })(root, 0, '');
  return out.join('');
}

const resolver = await loadResolver(resolverName);
const isRaw = resolver === raw;
// Raw parse needs no hook: the untyped view is the raw values. Records ending
// with LF cannot hold a value with LF, so parse refuses one; the hook
// rejection gets the input line and the path (#22).
const recordValue = value => typeof value === 'string' && value.includes('\n')
  ? reject('E_RECORD', 'a value holds LF; choose another --rs') : value;
const fromScalar = isRaw ? undefined
  : operation === 'parse' && rs === '\n' ? scalar => recordValue(resolver.fromScalar(scalar)) : resolver.fromScalar;
// Index of the first ill-formed UTF-8 sequence (Unicode table 3-7), or -1.
// Overlong forms, surrogates and code points above U+10FFFF are ill-formed.
function malformedAt(bytes) {
  for (let i = 0; i < bytes.length;) {
    const lead = bytes[i];
    let size = 0;
    let low = 0x80;
    let high = 0xbf;
    if (lead < 0x80) { i++; continue; }
    if (lead >= 0xc2 && lead <= 0xdf) size = 1;
    else if (lead >= 0xe0 && lead <= 0xef) [size, low, high] = [2, lead === 0xe0 ? 0xa0 : 0x80, lead === 0xed ? 0x9f : 0xbf];
    else if (lead >= 0xf0 && lead <= 0xf4) [size, low, high] = [3, lead === 0xf0 ? 0x90 : 0x80, lead === 0xf4 ? 0x8f : 0xbf];
    else return i;
    for (let k = 1; k <= size; k++, low = 0x80, high = 0xbf) if (!(bytes[i + k] >= low && bytes[i + k] <= high)) return i;
    i += size + 1;
  }
  return -1;
}
// UTF-8 input, BOM kept, so the core's character check judges every
// character. A malformed sequence becomes a lone surrogate, which that check
// rejects on its line; nothing after it is read.
function decode(bytes) {
  try { return new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(bytes); }
  catch { return new TextDecoder('utf-8', { ignoreBOM: true }).decode(bytes.subarray(0, malformedAt(bytes))) + '\ud800'; }
}
let text;
try {
  if (file === '-') text = readFileSync(0);
  else if (!statSync(file).isFile()) throw new Error('not a regular file');
  else text = readFileSync(file);
} catch { ioError(file === '-' ? 'cannot read standard input' : 'expected a readable regular file or -'); }
text = decode(text);
let output = '';
try {
  if (operation === 'validate') validate(text, fromScalar, profile);
  else if (operation === 'parse') output = writeRecords(parse(text, fromScalar, profile), isRaw, text);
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
  const bytes = Buffer.from(output, 'utf8');
  for (let offset = 0; offset < bytes.length;) offset += writeSync(1, bytes, offset, bytes.length - offset);
} catch { ioError('cannot write output'); }
