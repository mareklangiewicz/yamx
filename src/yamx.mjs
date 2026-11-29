// YAMX core parser (#24) with the built-in raw resolver, for YAM(M) and YAM(B).
// The core finds where each scalar starts and ends and never gives it meaning:
// parse(text) returns the untyped view, whose scalars are exact source text.
// A resolver is a per-scalar hook (#16): parse(text, fromScalar) and
// generate(value, toScalar). toScalar(value, profile) also gets the profile,
// for isScalar. Error paths name keys and sequence indexes from 0, as the
// shell core does.
// @combined-begin
// Every function takes the profile last, 'M' or 'B', defaulting to B. The
// standalone files in dist/ have one profile and no profile argument.
// @combined-end

export class YamxError extends Error {
  constructor(code, line, message, path) {
    super(`${code} line ${line}: ${message}${path ? ` (at ${path})` : ''}`);
    this.code = code;
    this.line = line;
    this.path = path;
  }
}

// A resolver never knows lines or paths; the core adds them to its rejection.
class Rejection extends Error {
  constructor(code, message) {
    super(`${code}: ${message}`);
    this.code = code;
    this.detail = message;
  }
}
export function reject(code, message) { throw new Rejection(code, message); }

export const raw = Object.freeze({
  fromScalar: scalar => scalar,
  toScalar: value => typeof value === 'string' ? value
    : reject('E_VALUE', 'the raw resolver writes only strings'),
});

const fail = (code, line, message, path) => { throw new YamxError(code, line, message, path); };
const maxDepth = 32;
const keyPattern = /^[A-Za-z_$/][A-Za-z0-9_$./-]*$/;
// 1.1 readers turn these into booleans or null in any case form.
const excludedKeys = new Set(['null', 'true', 'false', 'yes', 'no', 'on', 'off', 'y', 'n']);
const indicators = new Set('?:,[]{}#&*!|>\'"%@`');

// @combined-begin
function checkProfile(profile) {
  if (profile !== 'B' && profile !== 'M') throw new TypeError('unknown profile');
}
// @combined-end
// The plain key rule; generate writes these keys bare.
export function isPlainKey(key) {
  return typeof key === 'string' && keyPattern.test(key) && !excludedKeys.has(key.toLowerCase());
}
// @balanced-begin
// The text a double-quoted key can hold: no escapes, so no " or \ (#22).
const isQuotedKeyText = key => /^[\x20\x21\x23-\x5b\x5d-\x7e]+$/.test(key);
// @balanced-end
// Whether generate can write the key: plain, or in B double-quoted.
export function isKey(key, profile = 'B') {
  checkProfile(profile);
  if (isPlainKey(key)) return true;
// @balanced-begin
  if (profile === 'B') return typeof key === 'string' && isQuotedKeyText(key);
// @balanced-end
  return false;
}
const showPath = path => path.reduce((text, key) =>
  typeof key === 'number' ? `${text}[${key}]` : text ? `${text}.${key}` : key, '');

// Index just past the closing quote, or -1. A backslash consumes the next
// character; which escape it forms is a resolver's business.
function quotedEnd(text) {
  for (let i = 1; i < text.length; i++) {
    if (text[i] === '\\') i++;
    else if (text[i] === '"') return i + 1;
  }
  return -1;
}
function isPlain(text) {
  const first = text[0];
  return !indicators.has(first) && first !== ' ' && !(first === '-' && (text.length === 1 || text[1] === ' '))
    && !text.includes(': ') && !text.includes(' #') && !text.endsWith(':') && !text.endsWith(' ');
}

// The one character rule (#22), by context:
// - 'document': printable ASCII and LF, and in B the code points from U+00A0
//   that YAML 1.1 and 1.2 both read as one ordinary character. Those exclude
//   C1 controls, U+2028 and U+2029 (1.1 line breaks), U+FEFF, U+FFFE, U+FFFF
//   and lone surrogates. The parser then admits them only inside
//   double-quoted scalars.
// - 'string': what a typed string may hold, the same plus TAB and CR.
// - 'record': what a record may carry, the same plus any other well-formed
//   character in B; the key, scalar and string checks judge those.
// Returns the index of the first unsupported character, or -1.
const contexts = new Set(['document', 'string', 'record']);
export function unsupportedCharacter(text, context = 'document', profile = 'B') {
  checkProfile(profile);
  if (!contexts.has(context)) throw new TypeError('unknown character context');
  const controls = context !== 'document';
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code === 10 || (code >= 32 && code <= 126) || ((code === 9 || code === 13) && controls)) continue;
// @balanced-begin
    if (profile === 'B') {
      // A surrogate pair is one code point from U+10000, all of them accepted.
      if (code >= 0xd800 && code <= 0xdbff && /[\udc00-\udfff]/.test(text[i + 1] ?? '')) { i++; continue; }
      const lone = code >= 0xd800 && code <= 0xdfff;
      if (context === 'record' ? code >= 0x80 && !lone : code >= 0xa0 && code <= 0xfffd && !lone
        && code !== 0x2028 && code !== 0x2029 && code !== 0xfeff) continue;
    }
// @balanced-end
    return i;
  }
  return -1;
}
const lineAt = (text, index) => text.slice(0, index).split('\n').length;

// The one scalar check (#16, #19): generate applies it to every written
// scalar, and resolvers use it to choose between plain and double-quoted.
export function isScalar(text, profile = 'B') {
  checkProfile(profile);
  if (typeof text !== 'string' || !text || text.includes('\n')) return false;
  // UTF-8 only inside a B double-quoted scalar (#22).
  if (profile === 'M' || text[0] !== '"' ? /[^\x20-\x7e]/.test(text) : unsupportedCharacter(text, 'document', profile) >= 0)
    return false;
  if (profile === 'M') return /^"[^"\\]*"$/.test(text);
  return text[0] === '"' ? quotedEnd(text) === text.length : isPlain(text);
}

function checkText(text, profile) {
  if (typeof text !== 'string') throw new TypeError('expected a string');
  if (!text) fail('E_EMPTY', 1, 'expected a collection');
  const bad = unsupportedCharacter(text, 'document', profile);
  if (bad >= 0) fail('E_CHARACTER', lineAt(text, bad), 'unsupported character');
  if (!text.endsWith('\n')) fail('E_NEWLINE', lineAt(text, text.length), 'expected a final LF');
}
// @balanced-begin
// UTF-8 is only for double-quoted scalars; keys, plain scalars and comments
// stay printable ASCII (#22).
function checkAscii(text, line) {
  if (/[^\x20-\x7e]/.test(text)) fail('E_CHARACTER', line, 'UTF-8 only inside a double-quoted scalar');
}
// @balanced-end

// @balanced-begin
// The value text starts with a non-space character and has no trailing space.
function lexScalar(value, line) {
  if (value[0] === '"') {
    const end = quotedEnd(value);
    if (end < 0) fail('E_SYNTAX', line, 'missing closing double quote');
    if (end < value.length && !/^ +#/.test(value.slice(end)))
      fail('E_SYNTAX', line, 'only a comment may follow a closing quote');
    return value.slice(0, end);
  }
  // A hash starts a comment only after a space; other hashes are scalar text.
  const hash = value.indexOf(' #');
  const scalar = hash < 0 ? value : value.slice(0, hash).trimEnd();
  if (value[0] === "'") fail('E_SYNTAX', line, 'single-quoted scalars are unsupported');
  if (!isPlain(scalar)) fail('E_SYNTAX', line, 'unsupported plain scalar; double-quote it');
  return scalar;
}
const emptyCollection = text => /^(\{\}|\[\])(?: +#.*)?$/.test(text) ? (text[0] === '{' ? new Map() : []) : undefined;

// @balanced-end
// Run a resolver hook: a rejection gets the line and the path (built only on
// failure), and any other error passes through unchanged.
function runHook(hook, input, line, path, profile) {
  try { return hook(input, profile); }
  catch (error) {
    if (error instanceof Rejection) fail(error.code, line, error.detail, showPath(path()));
    throw error;
  }
}
const resolve = (fromScalar, scalar, line, path, key) =>
  fromScalar ? runHook(fromScalar, scalar, line, () => [...path, key]) : scalar;

// @minimal-begin
function parseMinimal(text, fromScalar) {
  const root = new Map();
  const lines = text.slice(0, -1).split('\n');
  for (let index = 0; index < lines.length; index++) {
    const line = index + 1;
    const body = lines[index];
    const colon = body.indexOf(':');
    const scalar = body.slice(colon + 2);
    if (colon < 0 || body[colon + 1] !== ' ' || !/^"[^"\\]*"$/.test(scalar))
      fail('E_SYNTAX', line, 'expected key: "value" without \\ or " inside');
    const key = body.slice(0, colon);
    if (!isPlainKey(key)) fail('E_KEY', line, 'unsupported key');
    if (root.has(key)) fail('E_DUPLICATE', line, 'duplicate mapping key');
    root.set(key, resolve(fromScalar, scalar, line, [], key));
  }
  return root;
}

// @minimal-end
// Blank, space-only and comment lines hold no node, and every other line holds
// exactly one: the root has no line of its own.
const holdsNode = body => body !== '' && body[0] !== '#';
// The input line of the nth node after the root, counted from 1 in preorder,
// for callers that report on nodes after parsing, such as the CLI's records.
export function nodeLine(text, n) {
  const lines = text.split('\n');
  for (let index = 0; index < lines.length; index++) if (holdsNode(lines[index].trim()) && !--n) return index + 1;
  return lines.length;
}
// @balanced-begin
// One pass over lines with a stack of open collections, one per depth.
function parseBalanced(text, fromScalar) {
  const lines = text.slice(0, -1).split('\n');
  const stack = [];
  let root;
  let rootEmpty = false;
  let pending; // a `key:` or `-` line waiting for its child collection
  for (let index = 0; index < lines.length; index++) {
    const line = index + 1;
    const trimmed = lines[index].trimEnd();
    const body = trimmed.trimStart();
    // Only a line with UTF-8 needs the checks of where it may appear.
    const nonAscii = /[^\x20-\x7e]/.test(body);
    if (!holdsNode(body)) {
      if (nonAscii) checkAscii(body, line);
      continue;
    }
    const indent = trimmed.length - body.length;
    if (indent % 2) fail('E_SYNTAX', line, 'expected two-space indentation');
    const depth = indent / 2 + 1;
    if (depth > maxDepth) fail('E_DEPTH', line, 'maximum depth is 32');
    const kind = body === '-' || body.startsWith('- ') ? 'seq' : 'map';
    if (root === undefined) {
      if (indent) fail('E_SYNTAX', line, 'root must start at column 1');
      root = emptyCollection(body);
      if (root) { rootEmpty = true; continue; }
      root = kind === 'map' ? new Map() : [];
      stack[0] = { kind, node: root, path: [] };
    } else if (rootEmpty) fail('E_SYNTAX', line, 'content after an empty root');
    if (pending) {
      if (depth !== pending.depth + 1) fail('E_SYNTAX', line, 'expected an indented child collection');
      const node = kind === 'map' ? new Map() : [];
      pending.fill(node);
      stack[pending.depth] = { kind, node, path: pending.path };
      pending = undefined;
    } else if (depth > stack.length) fail('E_SYNTAX', line, 'unexpected indentation');
    stack.length = depth;
    const frame = stack[depth - 1];
    if (frame.kind !== kind) fail('E_SYNTAX', line, 'mixed collection kinds');
    let key;
    let value;
    if (kind === 'seq') {
      key = frame.node.length;
      value = body.slice(1).trimStart();
    } else {
      let colon;
      if (body[0] === '"') {
        // A quoted key ends at the next quote, which the colon must follow.
        const close = body.indexOf('"', 1);
        key = body.slice(1, close);
        colon = close + 1;
        if (nonAscii && close >= 0) checkAscii(key, line);
        if (close < 0 || body[colon] !== ':' || !isQuotedKeyText(key)) fail('E_KEY', line, 'unsupported quoted key');
      } else {
        colon = body.indexOf(':');
        if (colon < 0) fail('E_SYNTAX', line, 'expected key: value');
        key = body.slice(0, colon);
        if (nonAscii) checkAscii(key, line);
      }
      value = body.slice(colon + 1);
      if (value && value[0] !== ' ') fail('E_SYNTAX', line, 'expected a space after the colon');
      if (body[0] !== '"' && !isPlainKey(key)) fail('E_KEY', line, 'unsupported key');
      if (frame.node.has(key)) fail('E_DUPLICATE', line, 'duplicate mapping key');
      value = value.trimStart();
    }
    if (nonAscii) {
      // Everything after a closing quote, or the whole value, stays ASCII.
      const end = value[0] === '"' ? quotedEnd(value) : 0;
      if (end >= 0) checkAscii(value.slice(end), line);
    }
    if (!value || value[0] === '#') {
      // Reserve the slot now so the child keeps its position in the parent.
      const { node } = frame;
      let fill;
      if (kind === 'map') { node.set(key, undefined); fill = child => node.set(key, child); }
      else { node.push(undefined); fill = child => { node[key] = child; }; }
      pending = { depth, path: [...frame.path, key], line, fill };
      continue;
    }
    const child = emptyCollection(value) ?? resolve(fromScalar, lexScalar(value, line), line, frame.path, key);
    if (kind === 'map') frame.node.set(key, child);
    else frame.node.push(child);
  }
  if (pending) fail('E_SYNTAX', pending.line, 'missing child collection');
  if (root === undefined) fail('E_EMPTY', 1, 'expected a collection');
  return root;
}

// @balanced-end
export function parse(text, fromScalar, profile = 'B') {
  checkProfile(profile);
  if (fromScalar !== undefined && typeof fromScalar !== 'function')
    throw new TypeError('fromScalar must be a function');
  checkText(text, profile);
// @minimal-begin
  if (profile === 'M') return parseMinimal(text, fromScalar);
// @minimal-end
// @balanced-begin
  return parseBalanced(text, fromScalar);
// @balanced-end
}
// Validation is parsing with the same grammar, discarding the result.
export function validate(text, fromScalar, profile = 'B') { parse(text, fromScalar, profile); }

// Errors carry preorder node numbers, counting the root as 1; that equals the
// record line of the shell transport.
export function generate(value, toScalar, profile = 'B') {
  checkProfile(profile);
  if (typeof toScalar !== 'function') throw new TypeError('generate requires a toScalar function');
  const out = [];
  const path = [];
  const ancestors = new Set();
  let count = 0;
  function scalar(leaf, line) {
    const text = runHook(toScalar, leaf, line, () => path, profile);
    if (!isScalar(text, profile)) fail('E_SCALAR', line, 'the resolver wrote an invalid scalar', showPath(path));
    return text;
  }
  function visit(node, depth, prefix) {
    const line = ++count;
    if (depth > maxDepth) fail('E_DEPTH', line, 'maximum depth is 32', showPath(path));
    const isMap = node instanceof Map;
    if (!isMap && !Array.isArray(node)) {
      if (!depth) fail('E_SYNTAX', line, 'the root must be a Map or an array');
      out.push(`${prefix} ${scalar(node, line)}\n`);
      return;
    }
    if (profile === 'M' && depth) fail('E_SYNTAX', line, 'YAM(M) values are scalars', showPath(path));
    if (profile === 'M' && !isMap) fail('E_SYNTAX', line, 'the YAM(M) root is a Map');
    if (ancestors.has(node)) fail('E_SYNTAX', line, 'cyclic collection', showPath(path));
    const size = isMap ? node.size : node.length;
    if (!size) {
      if (profile === 'M') fail('E_EMPTY', line, 'expected at least one entry');
      out.push(`${prefix}${depth ? ' ' : ''}${isMap ? '{}' : '[]'}\n`);
      return;
    }
    if (depth) out.push(`${prefix}\n`);
    const indent = '  '.repeat(depth);
    ancestors.add(node);
    if (isMap) for (const [key, child] of node) {
      path.push(key);
      if (!isKey(key, profile)) fail('E_KEY', count + 1, 'unsupported key', showPath(path));
      visit(child, depth + 1, `${indent}${isPlainKey(key) ? key : `"${key}"`}:`);
      path.pop();
    } else for (let i = 0; i < node.length; i++) {
      path.push(i);
      if (!Object.hasOwn(node, i)) fail('E_SYNTAX', count + 1, 'sparse sequence', showPath(path));
      visit(node[i], depth + 1, `${indent}-`);
      path.pop();
    }
    ancestors.delete(node);
  }
  visit(value, 0, '');
  return out.join('');
}
