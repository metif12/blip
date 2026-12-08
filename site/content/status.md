# Status

`main` moves when a milestone's gate is met. v2 is the current line: tracks A–H below, each with its gate.

## Done in v2

- **Breaking batch** — insertion-order tables plus `sort-table`, verbatim `print` / `println` / bare `display`, opt-in nested `;=>`, and the one-spelling removals (`fn`, `def`, `car`/`cdr`, `begin`, literal `match`).
- **Macro auto-expansion** — bare macro calls expand at evaluation time, with a self-recursion guard and shadowing rules.
- **Core shrink (all six)** — `loop`, `dotimes`, `as->`, `cond->`, `struct-out`, `provide` are ordinary std macros; the machine no longer carries them (`provide`/`struct-out` stay no-ops until the modules-as-data design gives them meaning).
- **Embedded V+JS** — `blip build` writes deterministic bytes; every example is compared machine-vs-node.
- **Error pipelines** — `Result` combinators plus `use`, `match*`, and `let assert` in std.
- **Deterministic tooling** — `check` (arity, exhaustiveness, `--strict`), `fmt` fixed point, `doc`, `lsp` parity with `run`.
- **Fibers** — `spawn` / `resume` / `yield` with step budgets; machine only, emitter refuses cleanly.
- **PEGs as data** — grammar fixtures independent of `match`, failures as `Result`.
- **Numeric tower** — exact rationals, representation-strict equality, node parity.
- **Modules as data** — `(module-paths)` answers the loaded set in order.
- **Embedder surface** — frozen public API with stability notes, `blip.mod` capabilities, modular core.
- **Packaging** — DEB, MSI, RPM, Snap, AppImage, Flatpak, each with CI install-smoke.
- **Packages and tools** — resolution, verified installs, tool shims, workspaces, project lifecycle, introspection.

## Verified numbers

```
ok   self tail call 250k => 250000   (steps=7000021, kont=0)
ok   mutual tail call 2e4 => pong   (steps=400020,  kont=0)
ok   tail in cond 1e5 => 100000     (steps=2900021, kont=0)
ok   non-tail fib => 6765           (steps=503488,   kont=0)
```

Suites run in CI with zero `FAIL` lines, plus the reader probe over every example, the prelude, and both proof programs.

## Next

- **WASM backend** - run blip programs in the browser without a server. Blocked on V's wasm backend, which does not support `map` yet.
- **A growing prelude** — every new `lib/std.blip` name is ordinary blip, or the feature is missing.

Start with [getting started](getting-started.html), learn in the [tour](tour.html) or [Y minutes](y-min.html), measure in [benchmarks](benchmarks.html).
