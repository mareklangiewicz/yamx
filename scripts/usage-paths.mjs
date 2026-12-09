// The standalone usage paths (#21), each with the complete runtime file set it
// needs: per language, the core alone, core plus typed, core plus typed plus
// JSON, and the CLI with all four files. Size measurements, the isolated gate
// directories and the copy guide all read this one list, so a documented file
// set is also the tested file set.
export const profileFolders = { M: 'minimal', B: 'balanced' };
const shellRuntime = 'Shell builtins including `local` (dash, Bash, native zsh, BusyBox ash, Linux mksh); `cat`, `mkdir`, `rm` and private temporary storage only to stage standard input';
const jsRuntime = 'Native ES modules and language builtins';
const luaRuntime = 'Lua 5.1/LuaJIT or newer; builtins only';
const languages = [
  { language: 'shell', name: 'Shell', core: 'yamx.sh', typed: 'yamx-typed.sh', json: 'yamx-json.sh', cli: 'yamx-cli.sh',
    runtime: shellRuntime, cliRuntime: shellRuntime },
  { language: 'js', name: 'JavaScript', core: 'yamx.mjs', typed: 'yamx-typed.mjs', json: 'yamx-json.mjs', cli: 'yamx-cli.mjs',
    runtime: jsRuntime, cliRuntime: 'Node 24+; Node builtins' },
  { language: 'lua', name: 'Lua', core: 'yamx.lua', typed: 'yamx-typed.lua', json: 'yamx-json.lua', cli: 'yamx-cli.lua',
    runtime: luaRuntime, cliRuntime: 'Lua plus POSIX sh/test for regular-file checks' },
];
export const usagePaths = languages.flatMap(({ language, name, core, typed, json, cli, runtime, cliRuntime }) => [
  { key: `${language}-core`, language, label: `${name} core`, files: [core], runtime },
  { key: `${language}-typed`, language, label: `${name} core + typed`, files: [core, typed], runtime },
  { key: `${language}-json`, language, label: `${name} core + typed + JSON`, files: [core, typed, json], runtime },
  { key: `${language}-cli`, language, label: `${name} CLI`, files: [core, typed, json, cli], runtime: cliRuntime },
]);
