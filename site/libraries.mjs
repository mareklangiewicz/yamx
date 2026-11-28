// One profile's standalone JS files as the playground sees them: a document
// is parsed with the typed resolver (#25), then exported as JSON (#26).
export const profileLibrary = (core, typed, json) => ({
  YamxError: core.YamxError,
  validate: text => core.validate(text, typed.fromScalar),
  toJSON: text => json.toJSON(core.parse(text, typed.fromScalar)),
});
