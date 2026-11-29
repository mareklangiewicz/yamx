// JS API contract of the core (#24), its typed resolver (#25) and JSON
// export (#26): the untyped view, the per-scalar hook seam, generate checks,
// native typed values, YAML 1.1 and 1.2 readers, and JSON.stringify.
import { test, after } from 'node:test';
import assert from 'node:assert/strict';
import { parse as yamlParse } from 'yaml';
import { parse, validate, generate, raw, reject, isScalar, isKey, isPlainKey, unsupportedCharacter, YamxError }
  from '../src/yamx.mjs';
import * as typed from '../src/yamx-typed.mjs';
import { toJSON } from '../src/yamx-json.mjs';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const root = new URL('../', import.meta.url);
const scratch = mkdtempSync(join(tmpdir(), 'yamx-api-'));
after(() => rmSync(scratch, { recursive: true, force: true }));

const fails = (run, code, line, path) => assert.throws(run, error => error instanceof YamxError
  && error.code === code && error.line === line && (path === undefined || error.path === path)
  && error.message.startsWith(`${code} line ${line}: `));

test('parse without a hook returns the untyped view: Maps, arrays and exact scalar text', () => {
  const text = 'name: YAMX\nflag: "yes"\nitems:\n  - 3\n  - {}\n  -\n    k: "a\\"b" # c\nempty: []\n';
  assert.deepEqual(parse(text), new Map([['name', 'YAMX'], ['flag', '"yes"'],
    ['items', ['3', new Map(), new Map([['k', '"a\\"b"']])]], ['empty', []]]));
  assert.equal(validate(text), undefined);
  assert.deepEqual(parse(text, raw.fromScalar), parse(text));
});

test('the hook sees each scalar once, never keys or empty collections, in document order', () => {
  const seen = [];
  const value = parse('a: x\nb:\n  - "y"\n  - []\nc: {}\n', scalar => { seen.push(scalar); return scalar.length; });
  assert.deepEqual(seen, ['x', '"y"']);
  assert.deepEqual(value, new Map([['a', 1], ['b', [3, []]], ['c', new Map()]]));
});

test('a hook rejection gets the input line and the path; other errors pass through unchanged', () => {
  const noNorway = scalar => scalar === 'NO' ? reject('E_SPELLING', 'write "NO"') : scalar;
  fails(() => parse('countries:\n  - GB\n  # comment\n  - NO\n', noNorway), 'E_SPELLING', 4, 'countries[1]');
  fails(() => parse('a:\n  b:\n    -\n      c: NO\n', noNorway), 'E_SPELLING', 4, 'a.b[0].c');
  fails(() => parse('top: NO\n', noNorway), 'E_SPELLING', 1, 'top');
  // M scalars keep their quotes too.
  fails(() => parse('a: "x"\ntop: "NO"\n', scalar => scalar === '"NO"' ? reject('E_SPELLING', 'no') : scalar, 'M'),
    'E_SPELLING', 2, 'top');
  const bug = new RangeError('resolver bug');
  assert.throws(() => parse('a: x\n', () => { throw bug; }), error => error === bug);
});

test('a user resolver is a few lines: versions stay strings, everything else stays raw', () => {
  const versions = {
    fromScalar: scalar => /^\d+(\.\d+)+$/.test(scalar) ? { version: scalar } : scalar,
    toScalar: value => value?.version ?? raw.toScalar(value),
  };
  const text = 'python: 3.10\nname: x\n';
  const value = parse(text, versions.fromScalar);
  assert.deepEqual(value, new Map([['python', { version: '3.10' }], ['name', 'x']]));
  assert.equal(generate(value, versions.toScalar), text);
});

test('argument errors are TypeErrors, not document errors', () => {
  assert.throws(() => parse('a: x\n', 'raw'), TypeError);
  assert.throws(() => parse('a: x\n', undefined, 'X'), TypeError);
  assert.throws(() => parse(Buffer.from('a: x\n')), TypeError);
  assert.throws(() => generate(new Map()), TypeError);
  assert.throws(() => generate(new Map(), raw), TypeError);
  assert.throws(() => isScalar('x', 'X'), TypeError);
});

test('generate writes the canonical B layout with preorder node numbers in errors', () => {
  const shared = ['x'];
  const value = new Map([['a', shared], ['b', shared], ['c', [new Map(), [], new Map([['d', '"q"']])]]]);
  assert.equal(generate(value, raw.toScalar),
    'a:\n  - x\nb:\n  - x\nc:\n  - {}\n  - []\n  -\n    d: "q"\n');
  assert.equal(generate([], raw.toScalar), '[]\n');
  assert.equal(generate(new Map(), raw.toScalar), '{}\n');
  // Nodes: 1 root, 2 a, 3 a[0], 4 b, 5 b[0].
  fails(() => generate(new Map([['a', ['x']], ['b', [5]]]), raw.toScalar), 'E_VALUE', 5, 'b[0]');
  fails(() => generate(new Map([['a', ['x']], ['b', ['a: b']]]), raw.toScalar), 'E_SCALAR', 5, 'b[0]');
  fails(() => generate(new Map([['a', 'x'], ['a"b', 'y']]), raw.toScalar), 'E_KEY', 3, 'a"b');
  // A key outside the plain rule is double-quoted (#22).
  assert.equal(generate(new Map([['Yes', 'a'], ['123', new Map([[' x ', 'b']])]]), raw.toScalar),
    '"Yes": a\n"123":\n  " x ": b\n');
  fails(() => generate('x', raw.toScalar), 'E_SYNTAX', 1);
});

test('generate rejects every value raw cannot write, and malformed trees', () => {
  for (const leaf of [0, -0, 1.5, NaN, true, null, undefined, 1n, Symbol('s'), () => 1, {}, new Date(0), new Set()])
    fails(() => generate([leaf], raw.toScalar), 'E_VALUE', 2, '[0]');
  const cycle = new Map();
  cycle.set('self', cycle);
  fails(() => generate(cycle, raw.toScalar), 'E_SYNTAX', 2, 'self');
  // eslint-disable-next-line no-sparse-arrays
  fails(() => generate(['a', , 'c'], raw.toScalar), 'E_SYNTAX', 3, '[1]');
  let deep = 'x';
  for (let i = 0; i < 32; i++) deep = [deep];
  assert.equal(parse(generate(deep, raw.toScalar)).length, 1);
  fails(() => generate([deep], raw.toScalar), 'E_DEPTH', 34);
  fails(() => generate(new Map([[1, 'x']]), raw.toScalar), 'E_KEY', 2);
  // A resolver may produce invalid scalars; the core still refuses them.
  fails(() => generate(['x'], () => 'x\ny'), 'E_SCALAR', 2, '[0]');
  fails(() => generate(['x'], () => undefined), 'E_SCALAR', 2, '[0]');
});

test('isScalar is the one scalar check, per profile', () => {
  for (const text of ['x', '-5', 'a:b', 'a#b', '"a b"', '""', '"\\q"', '"\\""', 'C:\\x', '~', "Marek's"])
    assert.equal(isScalar(text), true, text);
  for (const text of ['', ' x', 'x ', 'a: b', 'a:', 'a #b', '-', '- x', "'x'", '"x', '"x"y', '"\\"', '[]', '{}',
    '#x', 'x\ty', 'x\ny', 'é', 1, null])
    assert.equal(isScalar(text), false, String(text));
  assert.equal(isScalar('"x"', 'M'), true);
  for (const text of ['x', '"a\\b"', '"a\\"b"', '"x" ']) assert.equal(isScalar(text, 'M'), false, text);
});

test('isPlainKey admits JSON Schema keywords and excludes 1.1 boolean and null words in any case', () => {
  for (const key of ['$schema', '$ref', '/path', 'a.b', 'A-b_c', '_', 'Yesno', 'nul']) assert.equal(isPlainKey(key), true, key);
  for (const key of ['', 'NO', 'Yes', 'oN', 'Y', 'n', 'NULL', 'True', '1a', '.a', '-a', 'a b', 'a:b', '"a"', 'é', 1])
    assert.equal(isPlainKey(key), false, String(key));
});

test('isKey is what generate can write: in B any printable ASCII text without " or \\, in M only plain keys', () => {
  for (const key of ['$schema', 'Yes', '123', 'a b', 'a: b # c', ' ', '-', "'"]) assert.equal(isKey(key), true, key);
  for (const key of ['', '"a"', 'a\\b', 'é', 'a\tb', 'a\nb', 1, null]) assert.equal(isKey(key), false, String(key));
  assert.equal(isKey('$schema', 'M'), true);
  for (const key of ['Yes', '123', 'a b']) assert.equal(isKey(key, 'M'), false, key);
  assert.throws(() => isKey('a', 'X'), TypeError);
});

test('isScalar admits accepted UTF-8 only inside a B double-quoted scalar (#22)', () => {
  for (const text of ['"caf\u00e9"', '"\u{1f600}"', '"\u00a0"', '"\ud7ff\ue000\ufffd"', '"\u{10ffff}"'])
    assert.equal(isScalar(text), true, text);
  for (const text of ['caf\u00e9', '"\u0085"', '"\u009f"', '"\u2028"', '"\u2029"', '"\ufeff"', '"\ufffe"', '"\uffff"',
    '"\ud800"', '"\udc00"', '"\udc00\ud800"', '"a\nb"', '"a\tb"'])
    assert.equal(isScalar(text), false, JSON.stringify(text));
  assert.equal(isScalar('"caf\u00e9"', 'M'), false);
});

test('unsupportedCharacter is the one character rule, for documents, strings and records', () => {
  assert.equal(unsupportedCharacter('a: "caf\u00e9 \u{1f600}"\n'), -1);
  assert.equal(unsupportedCharacter('a: "caf\u00e9"\n', 'document', 'M'), 7);
  assert.equal(unsupportedCharacter('a\tb'), 1);
  assert.equal(unsupportedCharacter('a\tb\r', 'string'), -1);
  assert.equal(unsupportedCharacter('ab\ud800'), 2);
  assert.equal(unsupportedCharacter('ab\udc00\ud800'), 2);
  // A record carries any well-formed character; the field checks judge it.
  assert.equal(unsupportedCharacter('a\u0085\u2028\ufeff\ufffe', 'string'), 1);
  assert.equal(unsupportedCharacter('a\u0085\u2028\ufeff\ufffe\t', 'record'), -1);
  assert.equal(unsupportedCharacter('a\x1b', 'record'), 1);
  assert.equal(unsupportedCharacter('a\x7f', 'record'), 1);
  assert.equal(unsupportedCharacter('a\ud800', 'record'), 1);
  assert.equal(unsupportedCharacter('a\u0085', 'record', 'M'), 1);
  assert.throws(() => unsupportedCharacter('a', 'document', 'X'), TypeError);
  assert.throws(() => unsupportedCharacter('a', true), TypeError);
});

test('parse rejects a lone surrogate, which only a JS string can hold, on its line', () => {
  fails(() => parse('a: "x"\nb: "\ud800"\n'), 'E_CHARACTER', 2);
  fails(() => parse('a: "x"\nb: "\udfff\ud800"\n'), 'E_CHARACTER', 2);
  assert.deepEqual(parse('a: "\ud83d\ude00"\n'), new Map([['a', '"\u{1f600}"']]));
});

test('generate writes UTF-8 scalars raw and refuses UTF-8 keys', () => {
  assert.equal(generate(new Map([['a', '"caf\u00e9"']]), raw.toScalar), 'a: "caf\u00e9"\n');
  fails(() => generate(new Map([['a', 'caf\u00e9']]), raw.toScalar), 'E_SCALAR', 2, 'a');
  fails(() => generate(new Map([['caf\u00e9', '"x"']]), raw.toScalar), 'E_KEY', 2, 'caf\u00e9');
});

test('YAM(M) shares the untyped view and generates key: "value" lines', () => {
  const value = parse('name: "yamx"\n$id: ""\n', undefined, 'M');
  assert.deepEqual(value, new Map([['name', '"yamx"'], ['$id', '""']]));
  assert.equal(generate(value, raw.toScalar, 'M'), 'name: "yamx"\n$id: ""\n');
  fails(() => generate(new Map([['a', 'plain']]), raw.toScalar, 'M'), 'E_SCALAR', 2, 'a');
  fails(() => generate(new Map([['a', new Map()]]), raw.toScalar, 'M'), 'E_SYNTAX', 2, 'a');
  fails(() => generate(['"x"'], raw.toScalar, 'M'), 'E_SYNTAX', 1);
  fails(() => generate(new Map(), raw.toScalar, 'M'), 'E_EMPTY', 1);
});

// Independent check of scalar boundaries: a YAML 1.2 reader with the failsafe
// schema reads every scalar as a string, decoding quotes. The test documents
// use only the \" and \\ escapes, whose decoding is unambiguous.
const oracle = text => yamlParse(text, { version: '1.2', schema: 'failsafe', mapAsMap: true });
const decode = scalar => scalar[0] === '"' ? scalar.slice(1, -1).replace(/\\(["\\])/g, '$1') : scalar;
function decoded(value) {
  if (value instanceof Map) return new Map([...value].map(([key, child]) => [key, decoded(child)]));
  if (Array.isArray(value)) return value.map(decoded);
  return decode(value);
}

test('scalar boundaries agree with an independent YAML 1.2 reader', () => {
  const documents = [
    'url: https://example.org/a#frag   # comment\ntime: 12:30\nwide:   a   b   \n',
    'q: "a \\" # b" # c\nback: "C:\\\\x"\nempty: ""\nhash: "#"\n',
    'odd: a"b\'c\\d\npipe: a|b|c\nsigns: -5 +1 ~\n$schema: x\n',
    '-\n  - x\n  -\n    a/b.c: y\n- {}\n- []\n',
    '"123": x\n"a: b # c": "caf\u00e9 \u{1f600}"\n" ": "\u00a0\ud7ff\ue000\ufffd\u{10ffff}" # end\n',
  ];
  for (const text of documents) assert.deepEqual(decoded(parse(text)), oracle(text), text);
});

// Seeded trees of scalars the core accepts and the oracle reads as the same
// strings: generate, then parse back, the core and the oracle.
function random(seed) {
  return () => { seed = (seed * 1103515245 + 12345) % 2147483648; return seed / 2147483648; };
}
test('seeded trees round-trip through generate and parse, and the oracle reads the same strings', () => {
  const next = random(24);
  const pick = list => list[Math.floor(next() * list.length)];
  const plainStart = 'abcXYZ_/$.~+-0123456789';
  const plainRest = 'ab Z09_-.:#|"\'\\/=';
  const scalar = () => {
    if (next() < 0.3) {
      let body = '';
      for (let i = Math.floor(next() * 6); i > 0; i--)
        body += pick(['a', ' ', '#', ':', '\\\\', '\\"', "'", '\u00e9', '\u65e5', '\u{1f600}', '\u00a0', '\ufffd', '\u{10ffff}']);
      return `"${body}"`;
    }
    let text = pick([...plainStart]);
    for (let i = Math.floor(next() * 8); i > 0; i--) text += pick([...plainRest]);
    return isScalar(text) ? text : 'fallback';
  };
  // Plain keys, and keys only double quotes can hold (#22).
  const key = () => pick(['a', 'b', '$ref', 'x.y', '/p', 'K_1', 'z-z', '123', 'Yes', 'a b', 'a: b', ' x ', '-', '#c', "'"]);
  const tree = depth => {
    if (depth > 3 || next() < 0.3) return depth ? scalar() : new Map();
    if (next() < 0.5) return Array.from({ length: Math.floor(next() * 4) }, () => tree(depth + 1));
    const map = new Map();
    for (let i = Math.floor(next() * 4); i > 0; i--) map.set(key(), tree(depth + 1));
    return map;
  };
  for (let round = 0; round < 300; round++) {
    const value = tree(0);
    const text = generate(value, raw.toScalar);
    assert.deepEqual(parse(text), value, text);
    assert.equal(generate(parse(text), raw.toScalar), text);
    assert.deepEqual(oracle(text), decoded(value), text);
  }
});

// Typed resolver (#25): spellings and records are in spec/typed_spec.sh;
// these are the native JS values.
test('typed reads null, booleans, safe-integer Numbers and strings', () => {
  const text = 'a: null\nb: true\nc: -42\nd: YAMX\ne: "123"\nf:\n  - false\n  - "a \\"q\\" \\\\"\n';
  assert.deepEqual(parse(text, typed.fromScalar),
    new Map([['a', null], ['b', true], ['c', -42], ['d', 'YAMX'], ['e', '123'], ['f', [false, 'a "q" \\']]]));
  fails(() => parse('a:\n  - 1\n  - 9007199254740993\n', typed.fromScalar), 'E_RANGE', 3, 'a[1]');
  // The five escapes, and UTF-8 kept as it is (#22).
  assert.deepEqual(parse('a: "1\\n2\\t3\\r4\\\\n"\nb: "caf\u00e9 \u{1f600}"\n', typed.fromScalar),
    new Map([['a', '1\n2\t3\r4\\n'], ['b', 'caf\u00e9 \u{1f600}']]));
  for (const escape of ['\\N', '\\L', '\\P', '\\0', '\\e', '\\x41', '\\u0041'])
    fails(() => parse(`a: "x${escape}"\n`, typed.fromScalar), 'E_ESCAPE', 1, 'a');
  fails(() => parse('a: "x"\nb: "\\n"\n', typed.fromScalar, 'M'), 'E_SYNTAX', 2);
});

test('isSafeIntegerText checks an integer spelling against the safe range by its digits', () => {
  for (const text of ['0', '-0', '9007199254740991', '-9007199254740991', '999999999999999'])
    assert.equal(typed.isSafeIntegerText(text), true, text);
  // A double rounds 9007199254740993 to 2^53; the digits decide first.
  for (const text of ['9007199254740992', '-9007199254740993', '10000000000000000'])
    assert.equal(typed.isSafeIntegerText(text), false, text);
});

test('typed writes -0 as 0 and rejects values it cannot represent, with the node number and path', () => {
  assert.equal(generate(new Map([['z', -0]]), typed.toScalar), 'z: 0\n');
  for (const value of [1.5, NaN, Infinity, -Infinity, 2 ** 53, -(2 ** 53)])
    fails(() => generate(new Map([['a', 1], ['v', [value]]]), typed.toScalar), 'E_RANGE', 4, 'v[0]');
  // Characters the core refuses, and controls other than LF, TAB and CR (#22).
  for (const value of ['\u0085', '\u009f', '\u2028', '\u2029', '\ufeff', '\uffff', '\ud800', 'a\udc00', '\u0000', '\u001b', '\u007f'])
    fails(() => generate(new Map([['v', value]]), typed.toScalar), 'E_STRING', 2, 'v');
  assert.equal(generate(new Map([['v', 'a\nb\tc\rd'], ['w', 'caf\u00e9'], ['x', '"\\']]), typed.toScalar),
    'v: "a\\nb\\tc\\rd"\nw: "caf\u00e9"\nx: "\\"\\\\"\n');
  for (const value of [undefined, 1n, () => 1, Symbol('s'), new Date(0), {}, new Number(1), new String('x')])
    fails(() => generate(new Map([['v', value]]), typed.toScalar), 'E_VALUE', 2, 'v');
});

test('typed quotes every YAM(M) string and leaves other M values to the core', () => {
  assert.equal(generate(new Map([['a', 'x'], ['b', '']]), typed.toScalar, 'M'), 'a: "x"\nb: ""\n');
  assert.deepEqual(parse('a: "x"\n', typed.fromScalar, 'M'), new Map([['a', 'x']]));
  for (const value of [1, true, null, 'say "hi"', 'C:\\x'])
    fails(() => generate(new Map([['v', value]]), typed.toScalar, 'M'), 'E_SCALAR', 2, 'v');
});

// Seeded trees of typed values: generate, then parse back; both oracles must
// read the generated text as the same values.
const yaml12 = text => yamlParse(text, { version: '1.2', schema: 'core', mapAsMap: true, intAsBigInt: true });
const yaml11 = text => yamlParse(text, { version: '1.1', schema: 'yaml-1.1', mapAsMap: true, intAsBigInt: true });
// The oracles read integers as BigInt, so a rounded double cannot hide a mismatch.
function bigints(value) {
  if (value instanceof Map) return new Map([...value].map(([key, child]) => [key, bigints(child)]));
  if (Array.isArray(value)) return value.map(bigints);
  return typeof value === 'number' ? BigInt(value) : value;
}
test('seeded typed trees round-trip, and YAML 1.1 and 1.2 readers read the same values', () => {
  const next = random(25);
  const pick = list => list[Math.floor(next() * list.length)];
  const limit = 2 ** 53 - 1;
  const leaf = () => {
    const roll = next();
    if (roll < 0.1) return null;
    if (roll < 0.2) return next() < 0.5;
    if (roll < 0.4) return pick([0, 1, -1, limit, -limit, Math.floor((next() - 0.5) * 2e6)]);
    let text = '';
    for (let i = Math.floor(next() * 7); i > 0; i--)
      text += pick(['a', 'Z', '_', '/', '0', '9', ' ', '#', ':', '-', '.', '"', '\\', '$', '~', 'yes', 'No', 'null', 'TRUE', '1e3', '|', ',', '[', '{', "'", '!', '&', '*',
        '\n', '\t', '\r', '\\n', '\u00e9', '\u{1f600}', '\u00a0']);
    return text;
  };
  // Plain keys, and keys only double quotes can hold (#22).
  const key = () => pick(['a', 'b', '$ref', 'x.y', '/p', 'K_1', 'z-z', '123', 'Yes', 'a b', 'a: b', ' x ', '-', '#c', "'"]);
  const tree = depth => {
    if (depth > 3 || next() < 0.3) return depth ? leaf() : new Map();
    if (next() < 0.5) return Array.from({ length: Math.floor(next() * 4) }, () => tree(depth + 1));
    const map = new Map();
    for (let i = Math.floor(next() * 4); i > 0; i--) map.set(key(), tree(depth + 1));
    return map;
  };
  for (let round = 0; round < 300; round++) {
    const value = tree(0);
    const text = generate(value, typed.toScalar);
    const back = parse(text, typed.fromScalar);
    assert.deepEqual(back, value, text);
    assert.equal(generate(back, typed.toScalar), text);
    assert.deepEqual(yaml12(text), bigints(value), text);
    assert.deepEqual(yaml11(text), bigints(value), text);
  }
});

test('YAML 1.1 and 1.2 readers read every accepted typed spelling the same way', () => {
  const text = 'nil: null\nt: true\nf: false\nz: 0\nmax: 9007199254740991\nmin: -9007199254740991\n' +
    'w: YAMX\np: /usr/local\nu: _x\nq: "yes"\nh: "$HOME"\ne: ""\ns: say "hi" \\o/\nesc: "\\"\\\\"\n';
  const expected = new Map([['nil', null], ['t', true], ['f', false], ['z', 0], ['max', 2 ** 53 - 1],
    ['min', 1 - 2 ** 53], ['w', 'YAMX'], ['p', '/usr/local'], ['u', '_x'], ['q', 'yes'], ['h', '$HOME'],
    ['e', ''], ['s', 'say "hi" \\o/'], ['esc', '"\\']]);
  assert.deepEqual(parse(text, typed.fromScalar), expected);
  assert.deepEqual(yaml12(text), bigints(expected));
  assert.deepEqual(yaml11(text), bigints(expected));
});

test('the readers agree on the typed spec documents, including M', () => {
  const documents = [
    'word: "true"\nnumber: "123"\nnorway: "NO"\nhome: "$HOME"\nempty: ""\nquote: "say \\"hi\\""\n' +
      'path: "C:\\\\tools\\\\"\npipe: "a|b # not a comment"\n',
    'odd: a,b[c]{d}\'e!f|g\ntime: x12:30\nurl: https://example.org/a#frag # c\n',
    'name: "yamx"\nempty: ""\n',
  ];
  for (const text of documents) {
    const value = bigints(parse(text, typed.fromScalar, text.startsWith('name') ? 'M' : 'B'));
    assert.deepEqual(yaml12(text), value, text);
    assert.deepEqual(yaml11(text), value, text);
  }
});

// JSON export (#26): format and records are in spec/json_spec.sh; these
// are the native JS values.
test('toJSON writes -0 as 0 and rejects what typed rejects, with the node number and path', () => {
  assert.equal(toJSON(new Map([['z', -0]])), '{\n  "z": 0\n}\n');
  assert.equal(toJSON([]), '[]\n');
  fails(() => toJSON(new Map([['a', 1], ['v', [1.5]]])), 'E_RANGE', 4, 'v[0]');
  fails(() => toJSON(new Map([['v', '\u0085']])), 'E_STRING', 2, 'v');
  // UTF-8 raw, and only the escapes JSON.stringify writes for these (#22).
  const text = 'a\nb\tc\rd"e\\f caf\u00e9 \u{1f600}';
  assert.equal(toJSON(new Map([['v', text]])), `{\n  "v": ${JSON.stringify(text)}\n}\n`);
  fails(() => toJSON(new Map([['v', undefined]])), 'E_VALUE', 2, 'v');
  fails(() => toJSON(new Map([['a"b', 1]])), 'E_KEY', 2, 'a"b');
  fails(() => toJSON('x'), 'E_SYNTAX', 1);
  const cycle = [];
  cycle.push(cycle);
  fails(() => toJSON(cycle), 'E_SYNTAX', 2, '[0]');
});

test('toJSON exports raw values as strings with their quotes', () => {
  assert.equal(toJSON(parse('a: "x"\nb: yes\n')), '{\n  "a": "\\"x\\"",\n  "b": "yes"\n}\n');
});

// Independent check: JSON.stringify of the same seeded values as plain
// objects. Plain keys never look like array indexes, and the seeded quoted
// keys avoid them too (a quoted "123" is one, which JS objects order first),
// so object key order is insertion order; __proto__ is an own property
// through fromEntries.
const plain = value => value instanceof Map ? Object.fromEntries([...value].map(([k, v]) => [k, plain(v)]))
  : Array.isArray(value) ? value.map(plain) : value;
test('seeded typed trees export exactly as JSON.stringify writes them', () => {
  const next = random(26);
  const pick = list => list[Math.floor(next() * list.length)];
  const leaf = () => pick([null, true, false, 0, -0, 7, -(2 ** 53 - 1), 2 ** 53 - 1, '', 'a"b', 'c\\d', 'x y', '{}',
    'a\nb', 't\tr\r', 'caf\u00e9', '\u{1f600}']);
  const key = () => pick(['a', '__proto__', 'constructor', '$ref', 'x.y', '/p', 'K_1', '0x808', '12to11', 'Yes', 'a b', 'a: b # c']);
  const tree = depth => {
    if (depth > 3 || next() < 0.3) return depth ? leaf() : new Map();
    if (next() < 0.5) return Array.from({ length: Math.floor(next() * 4) }, () => tree(depth + 1));
    const map = new Map();
    for (let i = Math.floor(next() * 4); i > 0; i--) map.set(key(), tree(depth + 1));
    return map;
  };
  for (let round = 0; round < 300; round++) {
    const value = tree(0);
    assert.equal(toJSON(value), `${JSON.stringify(plain(value), null, 2)}\n`);
  }
});

// The same independent check for the shell add-on, fed the records that the
// typed parse would give, and for the Lua CLI, fed the typed document: fewer
// trees, since each spawns a process.
const typedRecords = root => {
  const out = [];
  (function visit(value, depth, key) {
    const kind = value instanceof Map ? 'map' : Array.isArray(value) ? 'seq' : value === null ? 'null'
      : { string: 'str', number: 'int', boolean: 'bool' }[typeof value];
    out.push(`${depth}|${kind}|${key}|${kind === 'map' || kind === 'seq' || kind === 'null' ? '' : String(value)}\n`);
    if (kind === 'map') for (const [k, child] of value) visit(child, depth + 1, k);
    if (kind === 'seq') for (const child of value) visit(child, depth + 1, '');
  })(root, 0, '');
  return out.join('');
};
test('seeded typed records and documents export from shell and Lua exactly as JSON.stringify writes them', () => {
  const next = random(126);
  const pick = list => list[Math.floor(next() * list.length)];
  // Records end with LF, so a string here holds TAB and CR but no LF (#22).
  const leaf = () => pick([null, true, false, 0, 7, -(2 ** 53 - 1), 2 ** 53 - 1, '', 'a"b', 'c\\d', 'x|y', '{}',
    't\tr\r', 'caf\u00e9', '\u{1f600}']);
  const key = () => pick(['a', '__proto__', 'constructor', '$ref', 'x.y', '/p', 'K_1', '0x808', '12to11', 'Yes', 'a b', 'a: b # c']);
  const tree = depth => {
    if (depth > 3 || next() < 0.3) return depth ? leaf() : new Map();
    if (next() < 0.5) return Array.from({ length: Math.floor(next() * 4) }, () => tree(depth + 1));
    const map = new Map();
    for (let i = Math.floor(next() * 4); i > 0; i--) map.set(key(), tree(depth + 1));
    return map;
  };
  const library = '. ./src/yamx.sh && . ./src/yamx-json.sh && yamx_json -';
  const lua = process.env.YAMX_LUA || 'lua5.1';
  for (let round = 0; round < 30; round++) {
    const value = tree(0);
    const records = typedRecords(value);
    const expected = `${JSON.stringify(plain(value), null, 2)}\n`;
    const shell = spawnSync('dash', ['-c', library], { cwd: root, input: records, encoding: 'utf8' });
    assert.equal(shell.stdout, expected, `${records}${shell.stderr}`);
    const document = join(scratch, 'document.yaml');
    writeFileSync(document, generate(value, typed.toScalar));
    const fromLua = spawnSync(lua, ['src/yamx-cli.lua', '--resolver', 'typed', 'json', document], { cwd: root, encoding: 'utf8' });
    assert.equal(fromLua.stdout, expected, `${records}${fromLua.stderr}`);
  }
});
