# YAMX

A family of deliberately constrained YAML profiles for readable data and small,
independent tooling.

## Language

**YAMX**:
The project that defines and supports the YAM(X) family.

**YAM(X)**:
The family of YAML subsets whose profiles select curated bundles of features.

**Profile**:
A specified bundle of accepted syntax and decoded meanings. Profile letters do
not imply inclusion; each specification defines its relationships.

**JSON export**:
One-way conversion of a document accepted by a YAM(X) profile into JSON with the
same decoded data. It does not imply support for JSON input.

## Scalars and resolution (see the scalar-resolution map, #13)

Terms follow the YAML 1.2 spec where it has one, simplified; the YAML term is
noted where ours differs.

**Node**:
One piece of a document's tree: a scalar, a sequence or a mapping.

**Scalar**:
A node holding one piece of text rather than other nodes. In the untyped view
a scalar is its exact source text, including any quotes and escapes, for
example `true` or `"a\n"`; YAML's "double-quoted scalar" likewise includes
its quotes. A key is not a scalar here, even
when double-quoted, although YAML calls it a scalar node.
_Avoid_: token, scalar token, raw value, untyped string

**Value**:
What a resolver turns a scalar into, such as a string, a boolean, an integer
or null. Never call a value a scalar.

**Scalar style**:
How a scalar is written: plain (bare) or double-quoted. YAML's single-quoted,
literal and folded styles are unsupported constructs.

**Key**:
A mapping key: a string fixed by the core parser that never goes through a
resolver. A key is written plain or, where the profile allows it,
double-quoted; a quoted key has no escapes, so the key is the text between the
quotes and `"a"` is the same key as `a`.

**Core parser**:
The part of an implementation that accepts a profile's structure and finds
scalars, without giving scalars any meaning.

**Resolver**:
An optional add-on that turns scalars into values and values back into
scalars. YAML calls this a schema performing tag resolution.
_Avoid_: schema, type system

**Raw resolver**:
The resolver whose values are the scalars themselves.

**Typed resolver**:
The resolver that accepts only spellings that common YAML 1.1 and 1.2 readers
all read the same way, and rejects every other spelling.
