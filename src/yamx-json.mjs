// The YAMX JSON export add-on (#26): toJSON(value) serializes the values of
// parse(text, fromScalar), never document text (#20). It accepts exactly the
// typed resolver's value range: Maps, arrays, strings (#22), safe
// integers, booleans and null. Raw values are strings, so they export as JSON
// strings with their quotes.
import { generate } from './yamx.mjs';
import { toScalar } from './yamx-typed.mjs';

// Strings are written with UTF-8 raw, escaping only " and \ and the LF, TAB
// and CR a typed string may hold (#22); keys are printable ASCII.
const escapes = new Map([['"', '\\"'], ['\\', '\\\\'], ['\n', '\\n'], ['\t', '\\t'], ['\r', '\\r']]);
const quote = text => `"${text.replace(/[\\"\n\t\r]/g, c => escapes.get(c))}"`;
function write(value, indent) {
  const inner = `${indent}  `;
  if (value instanceof Map) return value.size ? `{\n${[...value].map(([key, child]) =>
    `${inner}${quote(key)}: ${write(child, inner)}`).join(',\n')}\n${indent}}` : '{}';
  if (Array.isArray(value)) return value.length
    ? `[\n${value.map(child => `${inner}${write(child, inner)}`).join(',\n')}\n${indent}]` : '[]';
  return typeof value === 'string' ? quote(value) : String(value); // -0 is written 0
}

// The core's generate checks do the validation: structure, keys, depth,
// cycles and the typed range, with preorder node numbers and paths. Its YAML
// text is discarded, so every scalar is a placeholder that both profiles
// accept: a raw M value such as '"x"' is exported although M cannot write it.
// Collection depth is bounded at 32, so nesting stays cheap.
const check = (value, profile) => { toScalar(value, profile); return '"x"'; };
export function toJSON(value) {
  generate(value, check);
  return `${write(value, '')}\n`;
}
