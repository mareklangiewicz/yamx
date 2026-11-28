// One profile's standalone JS files as the playground sees them: a document
// is parsed with the chosen resolver, typed (#25) or the core's raw one, then
// exported as JSON (#26). Raw values are scalars, so they export as strings.
export const RESOLVERS = ['typed', 'raw'];

export function profileLibrary(core, typed, json) {
  const fromScalar = { typed: typed.fromScalar, raw: core.raw.fromScalar };
  const resolve = resolver => {
    if (!fromScalar[resolver]) throw new TypeError(`unknown resolver: ${resolver}`);
    return fromScalar[resolver];
  };
  return {
    YamxError: core.YamxError,
    validate: (text, resolver = 'typed') => core.validate(text, resolve(resolver)),
    toJSON: (text, resolver = 'typed') => json.toJSON(core.parse(text, resolve(resolver))),
  };
}
