# P8 — WASM backend and `blip build`

Status: blocked on V's wasm backend (re-checked 2026-12-08: no `map`
support). `blip build <file>` already emits a self-contained JavaScript
module (P6). The `.wasm` target is the next step.

## What is needed

### 1. A WASM codegen for blip

blip's emit backend (vlib/blip/emit/) is a hand-written JS transpiler that
walks the reader's AST. A WASM backend would need the same walk producing
WASM instructions instead of JS. Two options:

- **Option A: reuse V's WASM backend.** Compile blip itself (the
  interpreter) to WASM, then embed the program as data. The interpreter runs
  the program in-browser. This is the "client-side playground" proof: the
  whole blip VM in a .wasm module, evaluating .blip source at runtime.
  Heavy (~MBs of WASM) but reuses everything.

- **Option B: a WASM codegen in emit/.** Mirror emit/mod.v but emit WASM
  text/binary. Much smaller output but duplicates the emitter and needs a
  WASM runtime for the primitives (print, read-file, etc.).

Option A is the honest first step: it proves embedding (blip runs in a
browser) without rewriting the emitter. Option B is an optimization for
later.

### 2. `blip build --target wasm`

`blip build <file> --target wasm` should produce a .wasm module. With
Option A, this means: compile main.v + the program to WASM using V's
`-b wasm` backend, embedding the program source. The current blocker is
that main.v uses OS-specific functions (`os.executable`, `os.path_separator`,
`os.exists`) that V's WASM backend does not support. These need `$if wasm`
guards with WASM-compatible alternatives (or compile-time defaults).

### 3. Client-side playground

A web page that loads the .wasm module, takes .blip source, and evaluates it.
This is the proof that blip is embedded in the strongest sense.

## First concrete step

Guard the OS-specific code in main.v with `$if !wasm` so `v -b wasm`
can compile blip. Then `blip build --target wasm` can invoke V's WASM
backend. Estimated: small changes to main.v (std_path, programs_path).

## Gate

`v -b wasm -o blip.wasm main.v` succeeds, and the resulting module evaluates
`(print "hello")` in a WASM runtime (node --experimental-wasm-modules or
browser).

## What does NOT transfer

V's WASM backend is incomplete (no full os module, no network). So the
WASM build of blip will be a subset: no file I/O, no LSP, no subprocess.
The REPL and `run` work on in-memory source; `emit-js` works (it's pure).
`blip build --target wasm` is for embedding the interpreter, not for
compiling arbitrary .blip programs to standalone .wasm.

## Findings (2026-10-30)

Superseded by the 2026-12-08 findings below; kept as the record of what 0.5.2 did.

The first concrete step (guarding OS-specific code) is done: every os.* call in
main.v and the six vlib/blip/* modules that use os is now behind
` $if !wasm32 ` / ` $if wasm32 ` guards, and the os import itself is
conditional. `main.v` no longer fails on `os.executable`/`os.read_file`.

What still blocks `v -b wasm -o blip.wasm main.v` is V's own standard
library, not blip code (the machine's old `defer`/`recover` net is gone
entirely -- errors are returned `!T` values on every backend now):

- `strconv` (`format_int`, `atof64`, `AtoF64Param`) does not compile
  for wasm32. Used by the reader (number parsing) and printer (number
  formatting).
- `v/embed_file` uses `os.read_bytes`, which is missing for wasm32.

These are V toolchain limitations. Until V's wasm32 backend provides them,
blip cannot be compiled to wasm. The guards are in place so that once V
catches up, `v -b wasm -o blip.wasm main.v` will succeed without further
blip changes.

`blip build --target wasm` reports this status honestly.

## Findings (2026-12-08, V 0.5.3)

Re-ran `v -path 'vlib|@vlib' -b wasm -o blip.wasm main.v` on V 0.5.3
(`26d024d`). The 0.5.2 `embed_file`/`os.read_bytes` failure is gone; the build
now fails with 20 errors in five files. The 2026-10-30 note that "the guards
are in place" is no longer accurate:

- `main.v` (4): unguarded `os` uses in `std_path`/`programs_path`
  (`os.path_separator`, lines 335/339), `auto_manifest`
  (`os.exists`/`os.read_file`, line 364) and `compile_one` (`os.read_file`,
  line 1441).
- `vlib/blip/mod.v:1156` (1): needs `strconv.AtoF64Param`, which the wasm
  backend does not provide -- `atof64`/`AtoF64Param` exist only in
  `atof.c.v` (C backend) and `atof.js.v` (JS backend).
- `vlib/blip/lsp/format.v` and `lsp/mod.v` (9): `strings.new_builder` /
  `write_string`, absent from the wasm backend. The LSP is not needed in a
  wasm build.
- `vlib/blip/migrate/mod.v:376` (6): `os.ls`, also absent. `migrate` is
  CLI-only and not needed in a wasm build either.

So the toolchain gap is narrower than in 0.5.2 but still real: no
`strconv.atof64`, no `strings.Builder`, and a thinner `os` on the wasm
backend. Reaching a green wasm build means excluding the CLI-only modules from
that target (a restructure, not a few guards) plus a pure-V float-parse
fallback. The build is still red and `blip build --target wasm` still reports
that.

The decisive gap is not stdlib: a one-line probe with `map[string]int` fails
with `the V wasm backend does not support type map[string]int yet`. The
machine's environment frames, prim table and macro set are all maps, so blip
cannot compile to wasm at all until the backend supports them. That is a V
toolchain feature, not something blip can guard around.