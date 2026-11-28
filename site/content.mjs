// Every visible text of the page, shared by all layouts. Layouts only arrange
// the sections rendered from this; they contain no text of their own. Strings
// marked `html` may contain trusted inline markup; everything else is text.

export const content = {
  notice: 'Experimental · Your input stays in your browser',
  brand: { name: 'YAMX', tagline: 'Small YAML profiles' },
  nav: [['profiles', 'Profiles'], ['playground', 'Try it'], ['copy', 'Copy']],
  github: 'GitHub ↗',
  layoutLabel: 'Layout',
  layouts: { A: 'Guided', B: 'Playground', C: 'Reference' },
  theme: { toLight: 'Light theme', toDark: 'Dark theme' },
  skip: 'Skip to content',

  hero: {
    eyebrow: 'YAM(X) · A family of YAML subsets',
    title: ['Readable data.', 'Small tools.'],
    lead: 'Keep the YAML features you need. Leave the rest out. YAMX defines small, explicit profiles that independent shell, JavaScript and Lua tools can validate, parse and generate.',
    primary: ['playground', 'Edit an example ↓'],
    secondary: ['profiles', 'Meet the profiles'],
    fine: 'Experimental · Two implemented profiles · Copy one readable file · No runtime packages',
  },

  profiles: {
    title: 'Two profiles. Explicit boundaries.',
    intro: 'Choose the features your data needs. B includes M and preserves its meanings; the specifications define that relationship.',
    list: [
      { id: 'B', name: 'YAM(B) — Balanced', tag: 'Default', summary: 'Nested collections, readable values and comments.',
        sample: 'name: YAMX\nactive: true\nitems:\n  - shell\n  - javascript\n',
        points: ['Maps and sequences, indented two spaces', 'Strings, safe integers, booleans and null', 'Comments and double-quoted strings'] },
      { id: 'M', name: 'YAM(M) — Minimal', tag: 'Smallest', summary: 'A tiny flat mapping. Every value is a string.',
        sample: 'name: "yamx"\nactive: "true"\ntool: "shell"\n',
        points: ['Plain keys and double-quoted strings', 'No nesting, comments or implicit types', 'A deliberately small grammar'] },
    ],
    fine: 'Command-line tools and libraries default to B; select M explicitly. Standalone files default to their one profile. Profile names describe feature bundles; they do not define an inclusion hierarchy.',
  },

  playground: {
    title: 'Try the boundaries.',
    intro: 'Edit an example or paste your own data. See what the selected profile accepts, then take the data to JSON. The typed resolver reads null, booleans, integers and strings, and rejects spellings that YAML readers disagree on. The raw resolver keeps every scalar as its exact text, quotes included.',
    profile: 'Profile',
    profileNames: { B: 'B · Balanced', M: 'M · Minimal' },
    resolver: 'Resolver',
    resolverNames: { typed: 'typed · values', raw: 'raw · exact text' },
    example: 'Example',
    reset: 'Reset example',
    input: 'YAMX input',
    edited: 'edited',
    original: 'example',
    output: 'JSON output',
    copy: 'Copy JSON',
    copied: 'Copied',
    copySelected: 'Selected: press Ctrl+C',
    valid: (profile, resolver) => `✓ Valid YAM(${profile}) · ${resolver} resolver · JSON ready`,
    lineHint: 'Show this line in the input',
    fixes: { 'final-lf': 'Add final newline' },
    pasted: { crlf: 'The pasted text used CRLF line endings. This editor converted them to LF; YAMX files must use LF, and the command-line tools and libraries reject CRLF.',
      cr: 'The pasted text contained CR characters. This editor converted them to LF; YAMX files must use LF, and the command-line tools and libraries reject CR.' },
    deferred: size => `Large input (${size.toLocaleString('en-US')} characters): live checking is paused so typing stays responsive.`,
    validate: 'Validate',
    footnotes: ['Your input stays in this page. Nothing is uploaded or stored.', 'Printable ASCII · LF line endings · Final LF required'],
  },

  copy: {
    title: 'Copy readable files.',
    intro: 'Choose a profile and a language, read the whole implementation, then copy the files you need into your project: the core, plus the typed resolver, the JSON add-on and the CLI. No YAMX installation, repository checkout, package or build step.',
    head: 'Profile',
    languages: [['shell', 'Shell'], ['js', 'JavaScript'], ['lua', 'Lua']],
    profileNames: { M: 'YAM(M) — Minimal', B: 'YAM(B) — Balanced' },
    download: 'download',
    sizes: 'Each row is a usage path: copy its file and every file above it into one directory. The typed resolver needs the core, the JSON add-on both, and the CLI all four. A size counts every byte and line of the whole path, including the license headers.',
    runtime: 'Runtime',
    curl: '<code>curl</code> is only the download step.',
    license: 'MIT licensed: keep each file’s header. These links are pinned to the revision this page was built from; each file’s <code>Source revision (SHA-256)</code> line identifies its assembly.',
    latest: 'Later versions',
    evidence: 'A small file is easier to read, but its size does not prove it is correct. The executable specification runs against these exact files, for each profile.',
    specs: 'Specifications',
    ci: 'CI results',
    full: 'Complete file sets and examples ↗',
  },

  boundaries: {
    title: 'Small by design.',
    predictable: ['Predictable data', 'Explicit grammar keeps the tooling manageable. Both profiles reject unsupported syntax. B leaves out anchors, tags, single-quoted and multiline strings, and nonempty flow collections.',
      'B limits node depth to 32 and numbers to safe decimal integers. Both profiles currently accept overlong keys beyond YAML’s implicit-key limit; see the profile specifications.'],
    bridge: ['A bridge to other tools', 'Export accepted documents as JSON while preserving their decoded data. JSON export is one-way. Parsing and generation within YAMX use its own documented representations.',
      'Shell uses POSIX utilities. JavaScript uses standard ES modules. Lua uses only builtins. None of them needs a runtime package.'],
    command: '# JSON export with the standalone B shell CLI\nsh yamx-cli.sh --resolver typed json catalog.yaml\n',
    specB: 'Read B’s specification ↗',
    specM: 'Read M’s specification ↗',
  },

  guide: {
    eyebrow: 'Field guide',
    items: [['hero', '01 · The idea'], ['profiles', '02 · Choose a profile'], ['playground', '03 · Try an example'],
      ['copy', '04 · Copy a file'], ['boundaries', '05 · Limits & tools']],
    fine: ['Experimental.', 'Small grammars.', 'Independent tools.'],
  },

  footer: {
    built: 'Built from',
    dirty: 'with uncommitted changes',
    revisions: 'standalone revisions',
    source: 'Source',
  },
};
