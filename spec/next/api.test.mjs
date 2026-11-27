// JS API contract of the next core (#24): the untyped view, the per-scalar
// hook seam, generate checks, and scalar boundaries checked against an
// independent YAML 1.2 reader.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parse as yamlParse } from 'yaml';
import { parse, validate, generate, raw, reject, isScalar, isKey, YamxError } from '../../src/next/yamx.mjs';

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
  fails(() => generate(new Map([['a', 'x'], ['Yes', 'y']]), raw.toScalar), 'E_KEY', 3, 'Yes');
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

test('isKey admits JSON Schema keywords and excludes 1.1 boolean and null words in any case', () => {
  for (const key of ['$schema', '$ref', '/path', 'a.b', 'A-b_c', '_', 'Yesno', 'nul']) assert.equal(isKey(key), true, key);
  for (const key of ['', 'NO', 'Yes', 'oN', 'Y', 'n', 'NULL', 'True', '1a', '.a', '-a', 'a b', 'a:b', '"a"', 'é', 1])
    assert.equal(isKey(key), false, String(key));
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
      for (let i = Math.floor(next() * 6); i > 0; i--) body += pick(['a', ' ', '#', ':', '\\\\', '\\"', "'"]);
      return `"${body}"`;
    }
    let text = pick([...plainStart]);
    for (let i = Math.floor(next() * 8); i > 0; i--) text += pick([...plainRest]);
    return isScalar(text) ? text : 'fallback';
  };
  const key = () => pick(['a', 'b', '$ref', 'x.y', '/p', 'K_1', 'z-z']);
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
