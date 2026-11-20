# PROTOTYPE, throwaway: yamx #16 resolver seam

Branch `prototype/resolver-seam` only. Never merge it.

- `index.html`: open it in a browser. A pure JS module runs four seam shapes
  (A: `parse` then `resolve`; A+: tokens carrying positions; B: a per-token hook;
  C: a resolver object) with the raw, typed and two user-written resolvers.
- `seam.lua`: shape C in Lua. Run `lua5.1 seam.lua`, `luajit seam.lua` or `lua5.4 seam.lua`.

The core here is a simplified B with the #15 token rules and the #18 typed
rules. It skips the depth limit, M and the shell entirely.
