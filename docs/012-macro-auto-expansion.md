# Macro auto-expansion design (v2, draft)

## Motivation

`defmacro` is defined but never fires under `run` or in the REPL: the
machine evaluates the arguments and applies the macro body as an ordinary
function, so the expansion is discarded and every branch of a control-flow
macro runs eagerly. That is the blocker recorded for Track A3 (core
shrink): std-level control-flow macros (`loop`, `dotimes`, `cond`
branches, `as->`) cannot be implemented until a bare macro call expands.

This document proposes the smallest change that makes a bare macro call
expand at evaluation time, without breaking the existing `(macex (f ...))`
spelling or emitter parity.

## Current behavior

- `defmacro` binds a name to a closure whose parameters receive the
  *unevaluated* argument forms. This binding is recorded in
  `Machine.macros []string` so `macex`/`macex1` can recognize it.
- Expansion happens only when the user explicitly writes
  `(macex (f ...))` or `(macex1 (f ...))`. Both build the argument list as
  data, apply the macro closure, and evaluate the returned form.
- A bare `(f ...)` goes through the ordinary call path: arguments are
  evaluated first, then the closure is applied. The macro body runs as a
  function and its result is returned as a value, not re-evaluated.

## Proposed semantics

A call whose head is a symbol listed in `Machine.macros` is an
*expansion site*, not a function call:

1. Do not evaluate the arguments.
2. Build the argument list exactly as `macex1` does today (forms as data).
3. Apply the macro closure to those arguments, yielding a `Value`.
4. Convert the result back to a form (the inverse of the existing
   `value_to_datum` boundary; if conversion fails, report a clean error).
5. Evaluate the resulting form in the same environment and continuation.
6. Count the expansion against `max_steps` and `max_kont`.

The existing `(macex ...)` and `(macex1 ...)` spellings keep working; they
become the explicit, non-expanding spelling (useful for inspecting an
expansion without evaluating it).

## Where the check goes

In the evaluator's call dispatch, before argument evaluation: if the
callee position is a symbol and that symbol is in `m.macros`, take the
expansion branch. This must happen *before* the callee is resolved to a
closure, so a macro passed as a first-class value (e.g. `(map my-macro xs)`)
is still treated as an ordinary closure -- auto-expansion applies only to
syntactic call position, matching the emitter's pre-pass.

## Safeguards

- **Expansion depth.** Add `Machine.macro_depth int` with a cap
  (`max_macro_depth`, default 1000). Exceeding it is a clean error
  (`macro expansion depth exceeded`), not a panic or infinite loop. This
  covers self-recursive macros such as `(defmacro loop (x) (loop x))`.
- **Step budget.** Each expansion charges one step (or the cost of
  evaluating the macro body, whichever is larger) so sandboxed embedders
  cannot hide work in expansion.
- **Quoted data.** Expansion only triggers in evaluated call position.
  Forms inside `quote` are data and are never inspected for macro heads,
  which falls out of the evaluator not descending into quoted literals.
- **Shadowing.** If a user rebinds a macro name to a non-macro value, the
  name must be removed from `Machine.macros` at the same time, otherwise a
  stale entry would force expansion of an ordinary function. `def`/`let`
  already know the name being bound; extend them to drop the entry when the
  new value is not a macro closure. (Alternative: keep `macros` as a set
  keyed by name and recompute on every binding; the simpler rule is
  "binding a name removes it from macros unless the value is a macro
  closure produced by defmacro".)
- **Emitter parity.** The JS emitter already expands macros in its pre-pass.
  Auto-expansion at runtime must agree: the emitter's expansion and the
  machine's must produce identical forms. The gate is the existing
  `emit_js` machine-vs-node parity on programs that use macros.

## Interaction with the std

With auto-expansion, `lib/std.blip` may define control-flow helpers as
macros, e.g. `(defmacro dotimes (n body) ...)`. Each such macro must
expand to forms using only core special forms (`if`, `let`, `begin`),
because the expansion runs through the same evaluator. The macro body
itself is evaluated at expansion time with the unevaluated argument forms
bound to its parameters, so it must be pure with respect to the calling
environment except through `gensym`.

## What does not change

- No new core special form is added; `defmacro` already exists.
- `macex`/`macex1` keep their current meaning.
- Hygiene is still manual (`gensym`).
- The emitter's pre-pass is unchanged; it remains the compile-time path.

## Gate

1. A new `tests/macros_auto.v` (or additions to `macros_gate.v`) proving:
   - `(defmacro when (t b) (list 'if t b))` followed by `(when #t 42)`
     answers `42` under `blip run`.
   - A macro expanding to a macro call chains correctly.
   - A self-recursive macro hits the depth cap with a clean error.
   - A macro name rebound to a function no longer auto-expands.
   - Quoted macro names are not expanded.
2. `emit_js` machine-vs-node parity on a program using a macro.
3. `examples_run` and `programs_run` remain green.
4. `genprims --check` unaffected (no new prims).

## Status

Implemented (2026-12-05): bare macro calls auto-expand at evaluation
time with a self-recursion guard and shadowing removal. `call_value`
gained a `swallow_errors` flag. The core-shrink std macros that depend
on this mechanism are not yet written.