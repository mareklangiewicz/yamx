// The YAMX typed resolver (#25): parse(text, fromScalar) and
// generate(value, toScalar). It reads only spellings that common YAML 1.1 and
// 1.2 readers all read the same way (#18); values are strings, booleans, null
// and safe-integer Numbers.

import { reject, isScalar } from './yamx.mjs';

const words = new Map([['null', null], ['true', true], ['false', false]]);
// 1.1 readers turn these into booleans or null in any case form.
const excluded = new Set(['null', 'true', 'false', 'yes', 'no', 'on', 'off', 'y', 'n']);
// A plain scalar reads as itself exactly when this holds; the words null, true
// and false are excluded, and integers never start with a letter, _ or /.
const plainString = text => /^[A-Za-z_/]/.test(text) && !excluded.has(text.toLowerCase());
// Whether an integer spelling, with an optional `-`, is within +-(2^53-1).
// It checks the digits, so no conversion can round first; the CLI's record
// reader uses it too.
export function isSafeIntegerText(text) {
  const digits = text.replace(/^-/, '');
  return digits.length < 16 || (digits.length === 16 && digits <= '9007199254740991');
}

// A double-quoted scalar is a string. The core guarantees that every
// backslash has a following character, so pairs decode left to right.
const decode = scalar => scalar.slice(1, -1).replace(/\\(.)/g, (_, c) =>
  c === '"' || c === '\\' ? c : reject('E_ESCAPE', 'only \\" and \\\\ are escapes'));

export function fromScalar(scalar) {
  if (scalar[0] === '"') return decode(scalar);
  if (words.has(scalar)) return words.get(scalar);
  if (/^(0|-?[1-9][0-9]*)$/.test(scalar)) {
    if (!isSafeIntegerText(scalar)) reject('E_RANGE', 'integers are limited to +-(2^53-1)');
    return Number(scalar);
  }
  if (scalar === '-0') reject('E_RANGE', '-0 is not an integer in every reader');
  if (!plainString(scalar))
    reject('E_SPELLING', 'unsupported plain spelling; double-quote a string');
  return scalar;
}

// Strings are written plain when they read back the same, otherwise
// double-quoted with only \" and \\; the core checks the result again.
export function toScalar(value, profile) {
  if (value === null) return 'null';
  if (typeof value === 'boolean') return String(value);
  if (typeof value === 'number') {
    if (!Number.isSafeInteger(value)) reject('E_RANGE', 'numbers are integers within +-(2^53-1)');
    return String(value); // -0 is written 0
  }
  if (typeof value !== 'string') reject('E_VALUE', 'typed values are strings, booleans, null and integers');
  if (/[^\x20-\x7e]/.test(value)) reject('E_STRING', 'strings are printable ASCII only');
  if (isScalar(value, profile) && plainString(value)) return value;
  return `"${value.replace(/[\\"]/g, '\\$&')}"`;
}
