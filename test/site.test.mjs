// Gate checks for the page: examples agree with their profiles, the DOM-free
// playground logic, layout purity and the build output. The headless-browser
// checks live in test/browser.test.mjs (a separate CI job).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { root } from '../scripts/distribute.mjs';
import { content } from '../site/content.mjs';
import { SECTIONS, renderSections } from '../site/sections.mjs';
import { defaultLayout, layouts } from '../site/layouts/index.mjs';
import { applyNewlineFix, createPlayground, lineOffset, newlineFixes, pastedLineEndings } from '../site/playground.mjs';
import { build, libraryFiles, pageExamples, siteData } from '../scripts/site.mjs';
import { RESOLVERS, profileLibrary } from '../site/libraries.mjs';
import * as minimal from '../dist/minimal/yamx.mjs';
import * as minimalTyped from '../dist/minimal/yamx-typed.mjs';
import * as minimalJson from '../dist/minimal/yamx-json.mjs';
import * as balanced from '../dist/balanced/yamx.mjs';
import * as balancedTyped from '../dist/balanced/yamx-typed.mjs';
import * as balancedJson from '../dist/balanced/yamx-json.mjs';

const M = profileLibrary(minimal, minimalTyped, minimalJson);
const B = profileLibrary(balanced, balancedTyped, balancedJson);
const libraries = { M, B };
const commit = 'a'.repeat(40);

// The manifest lists each example's expected rejection per resolver; a
// resolver it does not list must accept the example.
test('every page example agrees with its profile under each resolver', () => {
  const examples = pageExamples();
  const valid = (e, resolver) => !e.errors?.[resolver];
  assert.ok(examples.some(e => e.profile === 'B' && valid(e, 'typed')) && examples.some(e => e.profile === 'M' && valid(e, 'typed')));
  assert.equal(new Set(examples.map(e => e.id)).size, examples.length);
  for (const example of examples) {
    assert.deepEqual(Object.keys(example.errors ?? {}).filter(r => !RESOLVERS.includes(r)), [], `${example.id}: unknown resolver`);
    const library = libraries[example.profile];
    for (const resolver of RESOLVERS) {
      const label = `${example.id} ${resolver}`, expected = example.errors?.[resolver];
      if (!expected) { assert.doesNotThrow(() => library.validate(example.text, resolver), label); continue; }
      assert.throws(() => library.validate(example.text, resolver), error => error instanceof library.YamxError
        && error.code === expected.code && error.line === expected.line, label);
    }
  }
});

test('the examples show both core rejections and typed-only rejections', () => {
  const examples = pageExamples();
  const typedOnly = examples.filter(e => e.errors?.typed && !e.errors.raw);
  assert.ok(examples.some(e => e.errors?.typed && e.errors.raw), 'a core rejection');
  // Norway words, versions and dates: plain spellings typed refuses to guess.
  for (const spelling of [/: no$/m, /: \d+\.\d+\.\d+$/m, /: \d{4}-\d\d-\d\d$/m])
    assert.ok(typedOnly.some(e => e.profile === 'B' && spelling.test(e.text)), String(spelling));
  // Single quotes left the profiles (#13); they appear only as a core rejection.
  for (const e of examples) if (/'/.test(e.text.replace(/"[^"\n]*"|#.*$/gm, ''))) assert.ok(e.errors?.raw, `${e.id}: single quotes`);
});

test('the page leads with an example valid under every resolver', () => {
  const [first] = pageExamples();
  assert.equal(first.profile, 'B');
  assert.equal(first.errors, undefined);
});

const examples = [
  { id: 'b1', profile: 'B', label: 'one', text: "a: 1\n" },
  { id: 'b2', profile: 'B', label: 'two', text: 'b: "no"\n' },
  { id: 'm1', profile: 'M', label: 'three', text: 'a: "1"\n' },
];

test('each profile+example keeps its own draft; reset restores the original', () => {
  const p = createPlayground({ libraries, examples });
  assert.deepEqual([p.profile, p.exampleId, p.text, p.edited], ['B', 'b1', "a: 1\n", false]);
  p.edit("a: 2\n");
  assert.equal(p.edited, true);
  p.selectExample('b2');
  assert.equal(p.text, 'b: "no"\n');
  p.selectProfile('M');
  assert.equal(p.exampleId, 'm1');
  p.selectProfile('B');
  assert.equal(p.exampleId, 'b2', 'a profile returns to the example last shown');
  p.selectExample('b1');
  assert.equal(p.text, "a: 2\n");
  p.edit("a: 1\n");
  assert.equal(p.edited, false, 'editing back to the original is not a draft');
  p.edit('x');
  p.reset();
  assert.deepEqual([p.text, p.edited], ["a: 1\n", false]);
  assert.throws(() => p.selectProfile('X'), TypeError);
  assert.throws(() => p.selectExample('nope'), TypeError);
});

test('evaluation uses the selected profile’s library and its toJSON', () => {
  const p = createPlayground({ libraries, examples });
  assert.deepEqual(p.evaluate(), { state: 'valid', json: B.toJSON("a: 1\n") });
  p.selectProfile('M');
  assert.deepEqual(p.evaluate(), { state: 'valid', json: '{\n  "a": "1"\n}\n' });
  p.edit('a: 1\n'); // plain scalar: valid B, invalid M
  const result = p.evaluate();
  assert.equal(result.state, 'invalid');
  assert.equal(result.diagnostic.line, 1);
  assert.doesNotMatch(result.diagnostic.message, /^E_/, 'the code is not repeated in the message');
  assert.deepEqual(result.fixes, []);
});

test('the resolver defaults to typed; raw shows each scalar as its exact text', () => {
  const p = createPlayground({ libraries, examples });
  assert.deepEqual(p.resolvers(), ['typed', 'raw']);
  assert.equal(p.resolver, 'typed');
  p.edit('country: no\nname: "x"\n');
  const typed = p.evaluate();
  assert.deepEqual([typed.state, typed.diagnostic.code, typed.diagnostic.line], ['invalid', 'E_SPELLING', 1]);
  p.selectResolver('raw');
  assert.deepEqual(p.evaluate(), { state: 'valid', json: '{\n  "country": "no",\n  "name": "\\"x\\""\n}\n' });
  assert.equal(p.text, 'country: no\nname: "x"\n', 'the draft survives a resolver switch');
  p.selectProfile('M');
  assert.equal(p.resolver, 'raw', 'the resolver is independent of the profile');
  assert.deepEqual(p.evaluate(), { state: 'valid', json: '{\n  "a": "\\"1\\""\n}\n' });
  p.edit("a: 'x'\n");
  assert.equal(p.evaluate().diagnostic.code, 'E_SYNTAX', 'raw still rejects what the core rejects');
  assert.throws(() => p.selectResolver('json'), TypeError);
  for (const name of ['json', 'constructor', 'toString'])
    assert.throws(() => B.toJSON('a: 1\n', name), /unknown resolver/, `library: ${name}`);
});

test('a missing final LF is offered as an explicit fix, never applied silently', () => {
  const p = createPlayground({ libraries, examples });
  p.edit('a: 1');
  const result = p.evaluate();
  assert.deepEqual([result.state, result.diagnostic.code, result.fixes], ['invalid', 'E_NEWLINE', ['final-lf']]);
  assert.equal(p.text, 'a: 1');
  p.applyFix('final-lf');
  assert.equal(p.text, 'a: 1\n');
  assert.equal(p.evaluate().state, 'valid');
  assert.deepEqual(newlineFixes(''), []);
  assert.equal(applyNewlineFix('a\n', 'final-lf'), 'a\n');
  assert.throws(() => applyNewlineFix('a', 'crlf'), TypeError);
});

test('pasted CR and CRLF are reported because the editor converts them', () => {
  assert.equal(pastedLineEndings('a\r\nb'), 'crlf');
  assert.equal(pastedLineEndings('a\rb'), 'cr');
  assert.equal(pastedLineEndings('a\nb'), null);
});

test('input above the live limit waits for an explicit validation', () => {
  const p = createPlayground({ libraries, examples, liveLimit: 8 });
  p.edit('long: "123456"\n');
  assert.deepEqual(p.evaluate(), { state: 'deferred', size: 15 });
  assert.equal(p.evaluate(true).state, 'valid');
});

test('non-YAMX errors are bugs, not diagnostics', () => {
  const broken = { toJSON() { throw new RangeError('bug'); }, YamxError: B.YamxError };
  const p = createPlayground({ libraries: { B: broken }, examples: [examples[0]] });
  assert.throws(() => p.evaluate(), RangeError);
  assert.throws(() => createPlayground({ libraries, examples: [] }), TypeError);
  assert.throws(() => createPlayground({ libraries: { B }, examples }), /no library for profile M/);
});

test('lineOffset finds where a one-based line starts', () => {
  assert.deepEqual([1, 2, 3, 9].map(n => lineOffset('ab\ncd\n', n)), [0, 3, 6, 6]);
});

test('the copy guide lists each language’s four usage paths with their whole size', () => {
  const data = siteData(root, { commit, dirty: false });
  const html = renderSections(content, data).copy;
  const order = { shell: ['yamx.sh', 'yamx-typed.awk', 'yamx-json.sh', 'yamx-cli.sh'],
    js: ['yamx.mjs', 'yamx-typed.mjs', 'yamx-json.mjs', 'yamx-cli.mjs'],
    lua: ['yamx.lua', 'yamx-typed.lua', 'yamx-json.lua', 'yamx-cli.lua'] };
  for (const [profile, folder] of [['M', 'minimal'], ['B', 'balanced']]) for (const [language, files] of Object.entries(order)) {
    const label = `${profile} ${language}`;
    const cell = html.match(new RegExp(`<ol class="paths" data-profile="${profile}" data-language="${language}">(.*?)</ol>`))?.[1];
    assert.ok(cell, `${label}: cell`);
    const items = cell.match(/<li\b.*?<\/li>/g);
    assert.equal(items.length, 4, label);
    items.forEach((item, i) => {
      const where = `dist/${folder}/${files[i]}`;
      const texts = files.slice(0, i + 1).map(name => readFileSync(join(root, 'dist', folder, name), 'utf8'));
      const bytes = texts.reduce((sum, t) => sum + Buffer.byteLength(t), 0);
      const lines = texts.reduce((sum, t) => sum + t.split('\n').length - 1, 0);
      assert.match(item, new RegExp(`<code>${files[i]}</code>`), `${label} ${i}: file`);
      assert.ok(item.includes(`/blob/${commit}/${where}"`) && item.includes(`/${commit}/${where}"`), `${label} ${i}: pinned links`);
      assert.ok(item.includes(`${bytes.toLocaleString('en-US')} B · ${lines.toLocaleString('en-US')} lines`), `${label} ${i}: size ${bytes}`);
    });
  }
});

// Sentinel parts make anything a layout adds itself visible.
test('every layout renders every section exactly once and has no text of its own', () => {
  const parts = Object.fromEntries([...SECTIONS, 'guide'].map(id => [id, `<x-${id}></x-${id}>`]));
  assert.ok(layouts.some(l => l.id === defaultLayout));
  assert.equal(new Set(layouts.map(l => l.id)).size, layouts.length);
  for (const layout of layouts) {
    const html = layout.arrange(parts);
    for (const id of SECTIONS) assert.equal(html.split(`<x-${id}>`).length - 1, 1, `${layout.id}: ${id}`);
    assert.ok(html.split('<x-guide>').length <= 2, `${layout.id}: guide at most once`);
    assert.equal(html.replace(/<[^>]*>/g, '').trim(), '', `${layout.id} adds text`);
    assert.ok(content.layouts[layout.id], `${layout.id} has a picker label`);
  }
});

test('the build pins links and data to the commit and ships the exact libraries', () => {
  const directory = mkdtempSync(join(tmpdir(), 'yamx-site-build-'));
  try {
    const data = build(join(directory, 'out'), root, siteData(root, { commit, dirty: false }));
    for (const folder of ['minimal', 'balanced']) for (const name of libraryFiles)
      assert.equal(readFileSync(join(directory, 'out/lib', folder, name), 'utf8'), readFileSync(join(root, 'dist', folder, name), 'utf8'));
    for (const name of ['index.html', 'page.mjs', 'generated.mjs', 'styles.css', 'layouts/index.mjs']) assert.ok(existsSync(join(directory, 'out', name)), name);
    assert.match(data.copyExample, new RegExp(`/yamx/${commit}/dist/balanced\\n`));
    const parts = renderSections(content, data);
    assert.match(parts.copy, new RegExp(`raw\\.githubusercontent\\.com/mareklangiewicz/yamx/${commit}/dist/minimal/yamx\\.sh`));
    assert.match(parts.copy, new RegExp(`/blob/${commit}/spec/core_spec\\.sh`));
    assert.doesNotMatch(Object.values(parts).join(''), /\/(blob|yamx)\/main\//, 'only history links follow main');
    for (const p of data.profiles) assert.ok(parts.copy.includes(p.revision.slice(0, 12)));
    assert.throws(() => siteData(root, { commit: 'main', dirty: false }), /full commit id/);
  } finally { rmSync(directory, { recursive: true, force: true }); }
});
