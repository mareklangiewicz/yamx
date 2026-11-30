// Copy/download guidance generated from the committed dist/ files. Sizes,
// revisions, file lists, runtime dependencies and runnable examples in README.md
// and docs/distributions.md are written here; `--check` rejects any drift and
// test/copy-guide.test.mjs runs every example outside the checkout.
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { root } from './distribute.mjs';
import { profileFolders, usagePaths } from './usage-paths.mjs';

export const repository = 'https://github.com/mareklangiewicz/yamx';
export const rawBase = 'https://raw.githubusercontent.com/mareklangiewicz/yamx/main/dist';
const names = { M: 'M — Minimal', B: 'B — Balanced' };
// Accepted by both profiles with the same meaning: M values are double-quoted.
const document = 'name: "yamx"\n';
export const exampleOutput = '{\n  "name": "yamx"\n}\n';
const fetch = files => files.map(name => `curl -fsSLO "$base/${name}"`).join('\n');
const configFile = `printf '${document.replace('\n', '\\n')}' > config.yaml`;
const jsDocument = `'${document.replace('\n', '\\n')}'`;
const luaDocument = `'${document.replace('\n', '\\n')}'`;
const jsExample = body => `cat > example.mjs <<'EOF'\n${body}\nEOF\nnode example.mjs`;
const luaExample = body => `cat > example.lua <<'EOF'\npackage.path = './?.lua;' .. package.path\n${body}\nEOF\nlua example.lua`;
// Each usage path: its snippet after the downloads, and what it prints. The
// core alone gives the untyped view, where a scalar keeps its quotes.
const examples = {
  'shell-core': [`${configFile}\n. ./yamx.sh\nyamx_validate config.yaml\nyamx_parse config.yaml`, '0|map||\n1|scalar|name|"yamx"\n'],
  'shell-typed': [`${configFile}\n. ./yamx.sh\n. ./yamx-typed.sh\nyamx_parse --resolver typed config.yaml`, '0|map||\n1|str|name|yamx\n'],
  'shell-json': [`${configFile}\n. ./yamx.sh\n. ./yamx-typed.sh\n. ./yamx-json.sh\nyamx_parse --resolver typed config.yaml > records\nyamx_json records`, exampleOutput],
  'shell-cli': [`${configFile}\nsh yamx-cli.sh validate config.yaml\nsh yamx-cli.sh --resolver typed json config.yaml`, exampleOutput],
  'js-core': [jsExample(`import { parse } from './yamx.mjs';\nconsole.log(parse(${jsDocument}).get('name')); // throws YamxError on invalid input`), '"yamx"\n'],
  'js-typed': [jsExample(`import { parse } from './yamx.mjs';\nimport { fromScalar } from './yamx-typed.mjs';\nconsole.log(parse(${jsDocument}, fromScalar).get('name'));`), 'yamx\n'],
  'js-json': [jsExample(`import { parse } from './yamx.mjs';\nimport { fromScalar } from './yamx-typed.mjs';\nimport { toJSON } from './yamx-json.mjs';\nprocess.stdout.write(toJSON(parse(${jsDocument}, fromScalar)));`), exampleOutput],
  'js-cli': [`${configFile}\nnode yamx-cli.mjs validate config.yaml\nnode yamx-cli.mjs --resolver typed json config.yaml`, exampleOutput],
  'lua-core': [luaExample(`local yamx = require('yamx')\nprint(yamx.parse(${luaDocument})[1][2]) -- raises an error table on invalid input`), '"yamx"\n'],
  'lua-typed': [luaExample(`local yamx, typed = require('yamx'), require('yamx-typed')\nprint(yamx.parse(${luaDocument}, typed.from_scalar)[1][2])`), 'yamx\n'],
  'lua-json': [luaExample(`local yamx, typed, json = require('yamx'), require('yamx-typed'), require('yamx-json')\nio.write(json.to_json(yamx.parse(${luaDocument}, typed.from_scalar)))`), exampleOutput],
  'lua-cli': [`${configFile}\nlua yamx-cli.lua validate config.yaml\nlua yamx-cli.lua --resolver typed json config.yaml`, exampleOutput],
};

/** The documented example for one usage path, downloading from one profile folder. */
export function example(key, profile = 'B') {
  const { files } = usagePaths.find(path => path.key === key);
  return `base=${rawBase}/${profileFolders[profile]}\n${fetch(files)}\n${examples[key][0]}\n`;
}
/** What the example for one usage path prints. */
export const output = key => examples[key][1];

/** Facts about the committed artifacts: revision, and bytes/lines per usage path. */
export function facts(directory = root) {
  return Object.entries(profileFolders).map(([profile, folder]) => {
    const text = name => readFileSync(join(directory, 'dist', folder, name), 'utf8');
    const revisions = new Set(usagePaths.flatMap(p => p.files).map(name =>
      /Source revision \(SHA-256\): ([0-9a-f]{64})\n/.exec(text(name))?.[1]));
    if (revisions.size !== 1 || revisions.has(undefined)) throw new Error(`dist/${folder}: files disagree on source revision`);
    return { profile, folder, revision: [...revisions][0], paths: usagePaths.map(path => ({ ...path,
      bytes: path.files.reduce((n, name) => n + Buffer.byteLength(text(name)), 0),
      lines: path.files.reduce((n, name) => n + text(name).split('\n').length - 1, 0) })) };
  });
}

const number = n => n.toLocaleString('en-US');
const languages = [['shell', 'Shell'], ['js', 'JavaScript'], ['lua', 'Lua']];
const blocks = {
  // README: choose a profile, choose a language, copy what you need.
  selector: (all, up) => {
    const cell = (f, language) => f.paths.filter(p => p.language === language).map(p => {
      const name = p.files.at(-1);
      return `[\`${name}\`](${up}dist/${f.folder}/${name}) ([download](${rawBase}/${f.folder}/${name})) ${number(p.bytes)} B`;
    }).join('<br>');
    return ['| Profile | Shell | JavaScript | Lua |', '| --- | --- | --- | --- |',
      ...all.map(f => `| **${names[f.profile]}** | ${languages.map(([language]) => cell(f, language)).join(' | ')} |`),
      '', 'Each language has four files: the core, the typed resolver, the JSON add-on and the CLI.',
      'Each size is the total of that file and the ones above it, which it needs beside it.', '',
      '```sh', example('shell-cli').trimEnd(), '```', '', 'It prints:', '', '```json', exampleOutput.trimEnd(), '```'].join('\n');
  },
  // docs/distributions.md: complete file sets, measurements and revisions.
  sizes: (all, up) => [
    ...all.flatMap(f => [`${names[f.profile]}, files under [\`dist/${f.folder}/\`](${up}dist/${f.folder}),`
      + ` source revision \`${f.revision}\`:`, '',
      '| Usage | Required files | Bytes | Lines | Runtime dependencies |', '| --- | --- | ---: | ---: | --- |',
      ...f.paths.map(p => `| ${p.label} | ${p.files.map(n => `[\`${n}\`](${up}dist/${f.folder}/${n})`).join(', ')}`
        + ` | ${number(p.bytes)} | ${number(p.lines)} | ${p.runtime} |`), '']),
    'Download links:', '',
    ...all.map(f => `- ${names[f.profile]}: ${usagePaths.flatMap(p => p.files).filter((n, i, a) => a.indexOf(n) === i)
      .map(n => `[\`${n}\`](${rawBase}/${f.folder}/${n})`).join(', ')};`
      + ` [change history](${repository}/commits/main/dist/${f.folder}).`),
  ].join('\n'),
  // docs/distributions.md: one runnable example per usage path.
  examples: () => usagePaths.flatMap(p => ['', `${p.label}:`, '', '```sh', example(p.key).trimEnd(), '```', '',
    'prints:', '', '```', output(p.key).trimEnd(), '```']).slice(1).join('\n'),
};
export const targets = [['README.md', ['selector'], ''], ['docs/distributions.md', ['sizes', 'examples'], '../']];

/** Replace each generated block in text; markers must exist exactly once. */
export function render(text, blockNames, up, all) {
  for (const name of blockNames) {
    const begin = `<!-- copy-guide:${name} (generated by scripts/copy-guide.mjs; do not edit) -->\n`;
    const end = `<!-- /copy-guide:${name} -->\n`;
    const start = text.indexOf(begin), stop = text.indexOf(end);
    if (start < 0 || stop < start || text.indexOf(begin, start + 1) >= 0)
      throw new Error(`Missing or repeated copy-guide:${name} block markers`);
    text = text.slice(0, start + begin.length) + blocks[name](all, up) + '\n' + text.slice(stop);
  }
  return text;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const mode = process.argv[2];
  if (mode && !['--check', '--json'].includes(mode)) throw new Error('usage: node scripts/copy-guide.mjs [--check|--json]');
  const all = facts();
  if (mode === '--json') console.log(JSON.stringify({ rawBase, profiles: all }, null, 2));
  else for (const [file, blockNames, up] of targets) {
    const path = join(root, file), before = readFileSync(path, 'utf8'), after = render(before, blockNames, up, all);
    if (mode === '--check') { if (after !== before) throw new Error(`Stale copy guide: ${file}; run node scripts/copy-guide.mjs`); }
    else writeFileSync(path, after);
  }
}
