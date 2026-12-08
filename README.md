# blip

<img src="site/assets/logo.svg" alt="blip" width="44" height="44" align="left" style="margin-right: .7rem">

A Lisp dialect implemented in V, designed so that ordinary programs are written
**without macros** — while macros remain available for the cases that genuinely
need them.

S-expressions and a Racket-shaped surface, plus three things modern Lisps have
each solved separately and no single language has combined:

- **`match*`** — atomic multi-subject pattern matching (from Racket). Match two
  values at once without nesting one `match` inside another.
- **`use`** — callback capture that keeps chains flat instead of staircasing the
  indentation (from Gleam).
- **Opaque types** — encapsulation by export metadata, with no class system, no
  interfaces, and no multiple inheritance (from Gleam).

Execution is a CEK-style machine with an explicit heap stack: real tail calls,
cheap fibers (`spawn`/`resume`/`yield` with step budgets), and errors as values.

v2 uses one spelling per idea: `def`, `fn`, `car`/`cdr`, `begin`, literal
`match`, `.blip` files. Removed spellings come back with a pasted alias recipe
or `blip migrate`, never with a compat flag in core. Type information is
optional and erased: annotations plus runtime contracts, opt-in per program.

## Install

Requires stock V 0.5.3 — the official release archive
(`https://github.com/vlang/v/releases/tag/0.5.3`), not a master build.
Use `-cc gcc`: the default C backend fails on this checkout, and CI uses
the same flag.

### macOS & Linux

```sh
curl -fsSL https://metif12.github.io/blip/install.sh | bash
```

### Windows

```powershell
irm https://metif12.github.io/blip/install.ps1 | iex
```

### Docker

Three toolchains, each fetching the stock V 0.5.3 release, in
`docker/`. CI builds and runs all three on every push.

```sh
docker build -f docker/alpine.Dockerfile -t blip:alpine .
docker run --rm blip:alpine run examples/01_basics.blip
```

`docker/debian.Dockerfile` and `docker/nix.Dockerfile` build the same image
for the other two toolchains. Use `-f` with the file you want and `-t` to name
it; the three are interchangeable and differ only in the C toolchain.

> The images are built and exercised by CI but are **not** published to a
> registry. There is no `ghcr.io/metif12/blip` image, and no `docker run` from a
> remote will work until one is.

### From source

```sh
git clone https://github.com/metif12/blip.git && cd blip
v -cc gcc -path 'vlib|@vlib' -o blip main.v
```

The `v` there must be stock 0.5.3 (see above) — a master build resolves
project modules differently and fails the build. `install.sh` does the
whole thing: download the release V, then build blip.

## Build and test

```sh
./blip run examples/01_basics.blip

v -cc gcc -path 'vlib|@vlib' run tests/tail_calls.v       # a suite, direct from source
v -cc gcc -path 'vlib|@vlib' -o reader_probe reader_probe.v   # every example parses
./reader_probe examples/*.blip
```

## Three findings from M0

First verified on V 0.5.2 by the programs in `src/`; re-checked on V 0.5.3
(2026-12-08, per §7.2). Findings 2-3 no longer reproduce; finding 1 still
rejects, with a clearer diagnostic. They shaped the `Value` representation.

1. **A boxed sum type cannot represent a pair.** `struct cons_v { tail Lst }`
   is still rejected on 0.5.3, now with `sum type Lst cannot be defined
   recursively ... use &Lst or []Lst to break the cycle`. A cons cell is
   recursive by definition, so the representation V would give us for free
   does not work without indirection.

2. **A `voidptr` field is not a GC root.** The original design stored payloads
   behind `o voidptr`, and on 0.5.2 it silently corrupted programs: a
   2,000,000-cell cons chain walked **25 cells** after heap churn. Re-checked on
   0.5.3: the chain now survives intact (2,000,000 / 2,000,000, sum exactly
   correct) because structs are scanned conservatively under Boehm. The payload
   is still a typed `Payload` interface: a declared root under any collector,
   not a `voidptr` that works only by accident of conservative scanning.

3. **A method-less marker interface holding a struct is broken.** Not
   reproduced on 0.5.3 in dev or `-prod` builds (value and pointer payloads,
   with forced collection). `Payload` keeps its method as a free guard.

Finding 1 remains a V limitation, now with an explicit diagnostic.

## Branches and releases

| Branch | Role |
|---|---|
| `main` | stable. Releases are cut from here by pushing a `v*` tag. Protected. |
| `dev` | integration. Pull requests land here. |
| `<topic>` | a branch off `dev` |

`main` moves only when a milestone's gate is met, so it stays something a
person can depend on. `release.yml` verifies on the tag — nine suites
(`tail_calls`, `non_tail`, `loop_forms`, `binding_forms`, `embedding`,
`repl_golden`, `examples_run`, `programs_run`, `genprims`) plus `reader_probe`
and `genprims --check`; the full twenty-four-suite battery runs in `ci.yml` —
and builds the binaries and the
generated site. A
manual run of that workflow builds and verifies but does not publish, so a dry
run cannot create a release by accident.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). The short version: branch off `dev`, use
`-cc gcc`, keep all twenty-four suites at zero `FAIL` lines, and never hand-edit the
website — it is generated by `site/build.blip` from `site/content/*.md` and
`docs/*.md` through `site/layout.html`.

## The website

Generated, English-only for now, at **https://metif12.github.io/blip/**.

## Design notes worth knowing

- **The value representation was decided by the host language, not by taste.** The
  design document originally promised a three-way benchmark. Measurement turned
  out to be beside the point: on V 0.5.2 two of the three candidates could not be
  written at all. A 0.5.3 re-check (2026-12-08) leaves one hard limit -- a
  recursive sum-type variant still needs indirection -- while the GC-root and
  marker-interface findings no longer reproduce (see the M0 findings above).
- **`v -warn-about-allocs` and `-prealloc` arenas** are used from the start; V
  documents the latter as intended for compilers.
- **No generics.** V's own compiler skips monomorphization when building itself
  (`vlib/v/pref/pref.v:57`) for build speed; blip does the same.
- **The benchmark harness is not yet trustworthy.** It produced three wrong
  numbers before being fixed, including a 1000x unit error from coercing a
  `time.Duration` into nanoseconds. Treat its output as provisional.
- **The browser playground waits on V's wasm backend**, which does not support
  `map` yet -- and the machine's environments, prim table and macro set are all
  maps. `docs/p8-wasm.md` records the full 0.5.3 error inventory.

### Value source locations

The interpreter carries source provenance on runtime values, including individual
collection elements. Use `(source-location value)` to get a table with `:file`,
`:line`, `:column`, `:start`, and `:end`, or `nil` if the origin is unknown.
Lines and columns are 1-based; columns and the half-open `[start, end)` range
count UTF-8 bytes. Offsets refer to the source text at evaluation time.

```lisp
(def port 8080)
(source-location port)
; => {:column 14 :end 17 :file "config.blip" :line 1 :start 13}
```

Loading `config.blip` records its filename. V embedders can set `m.source` before
`m.run_str(src)`, call `m.load(path)`, or parse with
`m.arena.read_source(src, filename)`. Query `value.source_location()` in V;
it returns `?blip.SourceLocation` (`col` is the V field for column).

Literal values point to their literal text. Bindings, function arguments,
returns, and collection lookups preserve that origin, even after another file
is loaded. A newly computed value such as `(+ port 1)` points to that whole
expression; it has no single literal to replace. Generated syntax inherits its
producing expression's location, and value-to-datum conversion preserves origins.
Host-created values have no location until explicitly annotated or returned by
an evaluated expression. Provenance does not affect Lisp equality or printing.
The JavaScript emitter does not provide runtime provenance.

A config editor can use the filename and byte span to navigate to the source.
Re-evaluate after edits to refresh spans; this API records origins, not a history
of dependencies or a rule for rewriting computed expressions.
