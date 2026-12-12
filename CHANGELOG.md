# Changelog

Recent changes and the work behind them, newest first. Each entry names its
gate: a change without a test that fails without it does not land. The plan
lives in `docs/010-roadmap.md`; this file is the record.

### Nix image: put `/usr/local/bin` on PATH

- With libgc fixed the Nix build compiled blip and died on the next word:
  `blip version` answered `command not found` (exit 127). The binary was
  fine -- the base image's PATH has no `/usr/local/bin`, so neither the
  build-time check nor the exec-form `ENTRYPOINT ["blip"]` at container run
  time could resolve it. (`v` worked only because `/opt/v` gets its own
  `ENV` line later.) The profile `ENV` line now names `/usr/local/bin`
  explicitly, first. Gate: the `docker-images` job.

### Nix image: build blip with `-d use_bundled_libgc`

- With `gawk` in place the Nix build compiled V itself and died building
  blip: `Boehm GC library /opt/v/thirdparty/tcc/lib/libgc.a was not
  found`. V links `-gc boehm` programs against that bundled archive, which
  only exists when the prebuilt TCC bundle downloaded -- on Nix the bundle
  is host-incompatible (no `/lib64` loader), so V falls back to the system
  compiler and there is no archive. Alpine never hits this (the musl bundle
  downloads WITH its libgc.a); Debian uses the release archive, which ships
  it. The Dockerfile's blip line now passes `-d use_bundled_libgc`
  (compiles GC from V's `thirdparty/libgc` sources, exactly what the error
  message prescribes), scoped to this image only. Gate: the `docker-images`
  job.

### G4 shim: no backquotes in the generated POSIX sh

- Every shimmed invocation died under dash with
  `.../thome/bin/blip: 1: Syntax error: end of file unexpected`, failing
  the four G4 pin checks. The installed binaries were fine (valid ELFs
  that run directly); the shim never parsed: `shim_sh` quoted its
  no-version hint with backquotes inside a double-quoted `echo`, which
  dash reads as command substitution (`<version>` lexes as a redirect),
  and the error names the running script. The hint and the header
  comment now avoid backquotes entirely -- single quotes cannot appear
  there, they would end the V raw string -- and the doc comment records
  the invariant. Gate: `project` gains `G4 shim resolves default` (red
  without the fix, green with it) plus direct `G4 installed <v> runs`
  records proving the install healthy, and `unit` pins the shim
  backquote-free.

### Nix image: evict the base's git-minimal before installing git

- `docker-images` failed only on the Nix image at `nix-env -iA
  nixpkgs.gcc ...`: `error: Unable to build profile. There is a conflict`
  between `...-git-2.56.1/bin/git` and `...-git-minimal-2.56.0/bin/git`.
  The skew is the tell: the git-minimal side is pinned at the channel the
  `nixos/nix:latest` base was built from (its default profile ships
  `git-minimal`, verified live: `nix-env -q` on the base lists it), while
  `nix-channel --update` moves the requested `nixpkgs.git` forward. A
  requested package dragging git-minimal in as a dependency would version
  it with the fresh channel, not skew it -- so the collision is the stale
  profile entry, not the install set. `docker/nix.Dockerfile` now evicts
  anything git-minimal-shaped first, guarded (`if nix-env -q | grep -q...`)
  so a future base without it stays green; full `nixpkgs.git` is kept for
  parity with the Alpine image rather than downgrading to gitMinimal.
  Gate: the guarded evict was run both ways against the real base image
  (present: uninstalls `git-minimal`, exit 0; absent: no-op, exit 0); full
  proof is the `docker-images` job, which runs on every push to main and
  every PR.
- Follow-up (same job, next layer down): with the profile conflict fixed,
  the Nix build reached V's source build and died at
  `GNUmakefile: latest_tcc` with `select_linux_tcc.sh: line 258: sed:
  command not found`. The base image ships no `sed`/`grep`, and V's TCC
  probe plus `vc_compat.sh` need them; without `sed` the build dies before
  V's system-compiler fallback (which Nix needs anyway -- the prebuilt TCC
  bundle is glibc-linked and Nix has no `/lib64` loader). `nix.Dockerfile`
  now also installs `nixpkgs.gnused` and `nixpkgs.gnugrep`. Gate: the
  `docker-images` job.
- Follow-up (same job, one layer deeper): with `sed` present the build
  reached the bootstrap compile and died linking with `undefined reference
  to 'main'`. The cause is one step up: `vc_compat.sh` filters the snapshot
  through `awk -f vc_compat.awk`, and the base image ships no `awk`, so the
  filter dies and the compiler reads an empty stream. `nix.Dockerfile` now
  also installs `nixpkgs.gawk`. Gate: the `docker-images` job.

### V 0.5.3 toolchain, `os.exec` everywhere, docs as site entries

- Stock V moves 0.5.2 (`7647ce1`) to 0.5.3 (`c53fad0`; V3 is the default
  compiler, the fallback and `-new-compiler` are gone). Two master-only
  constructs broke the release build and now read release-first: `main.v`
  uses `$d('blip_version', '0.1.0')` instead of `$if` on an undefined flag
  (0.5.2 rejects it; the G4 fixture builds with
  `-d blip_version=0.2.0-fixture`), and `tools/genprims.vsh` plus
  `vlib/blip/lsp/mod.v` go through `x.json2` on 0.5.2 / top-level `json2`
  on 0.5.3. `V_VERSION` moves together in `ci.yml`, `release.yml`,
  `pages.yml`, `clib.yml`, all three Dockerfiles, and both install scripts;
  `V_MACOS_V3_NO_FALLBACK` is dropped everywhere (no fallback left to
  refuse). Gate: `genprims --check` plus the full battery green on the
  release compiler, with `blip version` reporting `0.1.0` by default.
- `os.execute`/`os.system` (deprecated in 0.5.3) are gone from every test
  and tool: plain spawns use `os.exec` with argument arrays (no shell
  quoting; the `vlib^|@vlib` cmd-escape and the spaceless-paths guard go
  away with it), redirections become `os.exec` plus `os.write_file`, and
  the two stdin cases (REPL golden, LSP serve) go through `os.Process`
  pipes. `.bat` shims still run through `cmd /c` with fixed arguments.
  Gate: `hostile`, `emit_js`, `repl_golden`, `unit`, `pkg_cli`, and
  `project` (31 checks, G4 fixture included) green on 0.5.3.
- Alpine and Nix build V 0.5.3 from source (`git clone` the tag plus
  `make`): the archive binary needs `GLIBC_2.34` pthread symbols that
  musl+gcompat does not provide (Alpine), and the Nix store has no
  `/lib64` loader for it (Nix). Debian (trixie) stays on the archive.
  Dead `transform_case` (the `case` desugarer, kept public after the v2
  removal) is deleted -- `api_coverage` fails any `pub fn` no test or
  program engages; `provenance` expectations are re-pinned to `(def ...)`
  (the `col 11`s were stale from `(define ...)`).
  Gate: `api_coverage` green, all three images build and smoke.
- Every file in `docs/` is a site entry: `site/build.blip` renders ten
  `docs/<slug>.html` pages straight from `docs/`, the docs hub lists them
  by category (Design, Guides, Internals, History), and the markdown
  renderer learned tables, ordered lists, and blockquotes to carry them
  (each with self-test asserts in `programs/markdown.blip`). Gate:
  `programs_run` (markdown ok), `repl_golden` (api freshness), `unit`
  (432 checks), `veb_server` (20/20 routes).

### `match*` fixed without breaking anything (roadmap §10 item 5 done)

- Two faults, both with failing-before proof. (a) Pattern side:
  `transform_match_star` folded the clause body into the pattern, so every
  multi-pattern clause missed (`blip run` on the new asserts: `assertion
  failed` before, `"match ok"` after). (b) Subject side: both engines kept
  the subject form's `list` head as subject zero (`+: + expects an integer,
  got #<primitive list>` after fixing only (a)), so every arity missed;
  `vlib/blip/emit/pattern.v` had the same fault. Both now strip the head:
  `(list s1 s2 ...)` and the bare grouping `(s1 s2 ...)` build
  `(list s1 s2 ...)`; a bare variable passes through unwrapped.
- Gate: three new asserts in `examples/03_match.lip` (binding, mixed
  literal/binder, miss-falls-through via `safe-div`); full suite green
  (`binding_forms`, `emit_js` 29 with node-run parity, `examples_run`,
  `programs_run`, `repl_golden`, `contracts`, `lsp`, `hostile`,
  `macros_gate`, `genprims --check`). JS parity proven by hand:
  `match*` emits `blip.list(1, 2)` (not `blip.list(list, 1, 2)`) and node
  prints `3` where the machine prints `3`.
- Docs use only the canonical shape going forward: `(list ...)` subject,
  `[(p1 p2 ...) body]` clause. The site tour/index bare-grouping examples
  (`(match* ((ok 1) 2) ...)`) are rewritten to it with the same answers
  (`3`, `nil`); the tour's "answers with its last pattern" becomes "answers
  with its body". Tour snippets were run before being written.

### `blip check` understands `def`, and the docs lose their superlatives

- `check_source` collects signatures from `def` exactly like `define`, and
  `check_form` checks `def` bodies with `check_define`. Previously a
  canonical-`def` file was invisible to the checker: no arity or type
  diagnostics, where the same file spelled `define` reported them.
  Gate: `tests/contracts.v` (`check def clean`, `check def arg type` --
  the latter fails without the two one-line changes).
- Superlative cleanup, no behavior change: `blip_in_y_min.md` and the site
  tour no longer call labelled arguments "the best fix"; the threading
  example answers 10 (measured), not 9; the design doc's feature table
  carries a datedness note instead of reading as a current claim.
- `docs/canonical-forms.md` gains the quiet synonyms (`do`/`begin`,
  `#:when`/`when`, single-named `last`) and documents that error messages
  still name the historical spelling.

### Docs: canonical forms, a beginner tour, and a `match*` finding

- New `docs/canonical-forms.md`: one advertised spelling per idea (`fn`,
  `def`, `car`/`cdr`, `.blip`), an explicit compatibility list
  (`lambda`/`λ`, `define`, `first`/`rest`, `.lip`, deprecated `.vl`), and
  the deliberate non-aliases (`print` vs `display`, `->` vs `->>`,
  `=` vs `eq?`) plus the open `keep`-vs-`filter` question.
- `blip_in_y_min.md` rewritten for newcomers: a Lisp-first section
  (S-expressions, prefix notation, quoting), canonical spellings
  throughout, more worked examples (closures, recursion, threading),
  seven example programs (not six), and a pointer to the canonical doc.
- Finding, not a fix: `match*` multi-pattern clauses miss where the
  equivalent `match` hits -- `transform_match_star` folds the body into
  the pattern list. Recorded as roadmap §10 item 5 with the root cause
  and gate; the tour shows the shape without claiming an answer.
- Gate: every new tour claim was run through `blip run` in a probe file
  before being written (sum, adder closure, `fact`, `vector-append`,
  threading, labelled args); `03_match` keeps zero `match*` asserts,
  which is exactly the gap item 5 names.

### Verbatim `print` plus `println` (landed, v2)

`print` writes its joined arguments with no trailing newline and `println`
is the old `print` (same joining, then the line ends); `display` is bare
(strings without quotes) plus no newline, the Scheme spelling. Landed behind
the version bump with a migration note: every line-ending `print` in
`examples/`, `programs/`, the tour, and `blip_in_y_min.md` became `println`;
`blip test` comparisons needed no changes (fragments join before comparing).
Machine routes `print`/`display` through `host_write` (verbatim) and
`println` through `host_print` (one line); the emitter's prelude does the
same split (`process.stdout.write` vs `console.log`), with `display` added
alongside `println` (both were missing from the backend). Gate, all green:
`tests/embedding.v` (verbatim transcript vs lines pins), `tests/emit_js.v`
(verbatim-concatenation, println, bare-display parity plus all example
transcripts), `tests/programs_run.v` (newline-insensitive hello-world gate,
unchanged), `tests/repl_golden.v` (golden input uses `println`; fixture
byte-identical).

### `json` is gone: migrate to `json2` on the master toolchain

- Master removed the cJSON-based `json` module (`vlib/v/types/checker.v`
  fails the import), so `vlib/blip/lsp/mod.v` goes through `v fmt -w`: import
  becomes `json2`, `decode(T, s)` becomes `decode[T](s)`, every `encode(x)`
  gains the classic-compatible flags. `@[json: ...]` attributes stay -- both
  modules honor them. Gate: `tests/lsp.v`, 26 checks green, plus a `main.v`
  build that died on the import before and links after.
- `tools/genprims.vsh` drops its ~270-line hand-written JSON DOM for
  `json2.decode[Any]` plus small `jmap`/`jarr`/`jstr`/`jbool` readers, and
  `collect_sigs` is rewritten for the master AST shape: `files` hold
  `children`, a function is `kind: fn_decl` with the name in `value` and the
  return in `type`, params are `kind: param` children, and a method is a
  `param` child with `op == 'dot'`. `is_pub` stays textual (the AST still
  carries no visibility flag). Gate: `tools/genprims.vsh --check` green and
  `tests/genprims.v` green against the master vlib -- the 8 `math-*` prims
  regenerate byte-identical.

### `.vl` is deprecated, `.blip` is the source extension

- `Machine.load` still loads a `.vl` file, but records
  `blip: <path>: .vl is deprecated and will be removed; rename to .blip`
  in `m.warnings` instead of failing or printing into captured output.
  `examples/lib/*.vl` are renamed to `*.blip`, `06_modules` requires them by
  the new name, and `blip new` scaffolds `main.blip`. Removal is registered
  here, not just intended: `.lip` programs are untouched.
- Gate: `tests/embedding.v` (`vl_extension_load_warns_deprecation` -- loads
  AND warns, verified failing before the `load()` entry existed) plus
  `tests/examples_run.v` (06_modules green on the renamed files).

### `λ` is an alias for `fn`, and `fn` is canonical

- `((λ [x] (* x x)) 7)` is `(fn [x] ...)` with a Racket spelling: same vector
  params, same body, one implementation (`eval_special` + `special_form` +
  `check` + both emitter paths + the LSP keyword list route it). `lambda`
  stays the alias for Scheme/Elisp/Steel migrants. `#(...)` was refused, not
  postponed: `#(` already reads a bytes literal (`blip_in_y_min.md`), so a
  Clojure-style shorthand there would break existing programs.
- Gate: `tests/binding_forms.v` (applies, closes over scope, rest params --
  verified failing with `unbound identifier: λ` before the `special_form`
  entry existed). `tests/emit_js.v` shows no NEW failures with the change:
  28 checks, the same 2 pre-existing `03_match`/`04_errors` failures as the
  base commit, proven by running the suite stashed and unstashed.

### Reader: lexing+reading is 1.3-8x faster, output byte-identical

- Hot loops index the source directly instead of calling `peek`/`next`/
  `eof` per byte (`skip_ws`, token scans, the string fast path, bar
  symbols, block comments). Delimiters are a jump table, not a 14-way OR.
- Integers parse in one pass with no token materialization (overflow
  falls back to the exact old `atoi64`-then-`atof64` path). Strings without
  escapes and plain symbols/keywords are shared slices, not buffer+copy.
  `set_pos`+origin is one arena visit; collection items pre-size to 8.
- Measured with `src/bench_reader.v` (best-of-3 per process, median of 3
  alternating A/B runs, same flags, stock V 0.5.2), MB/s before -> after:
  identifiers 17.9->39.4 (2.2x), integers 10.3->40.2 (3.9x), strings
  36.1->113.0 (3.1x), comments ~71.5->~572 (~8x, noisy at these sizes),
  quoted 3.7->4.8 (1.3x), mixed real corpus 20.8->35.7 (1.7x). Dense tiny
  forms remain per-form-overhead bound; that is the documented floor.
- Gate: byte-identical `reader_probe` output on every example, the prelude,
  both proof programs and a hostile-input file, plus the full battery
  green. The bench itself is not a CI gate (timings vary by machine).

### M10: contracts, erased annotations, `blip check`

- `(define/contract (halve x) (->/c even?) (/ x 2))` checks its arguments
  on every call (and its result when a trailing contract is given), desugared
  to `assert`, so a violation is an ordinary machine error. Gate:
  `tests/contracts.v` (28 checks: domain/range violations, define-time
  shape errors, tail-call preservation, erasure).
- `(define (add (x int) (y int)) int ...)` annotates without checking at run
  time: the machine erases every annotation, and `blip check` reports the
  mismatches (arity, literal argument types, declared return) without
  evaluating anything. Unknown names are never errors. Zero false
  positives across all examples, the prelude, and both proof programs.
- The emitter erases annotations and refuses `define/contract` loudly
  rather than emitting an unchecked program.

### Unpinned: blip builds on stock V 0.5.2

- No `V_COMMIT`/`VC_COMMIT` anywhere. The toolchain is the official 0.5.2
  release archive (`V 0.5.2 7647ce1`), downloaded -- not built from a vlang/v
  master commit, with no vc bootstrap beside it. Gate: `tests/unit.v`
  `install_pins` now asserts one `V_VERSION` spelled the same in ci.yml,
  both installers, both site copies, and the three Dockerfiles, and refuses
  any `git clone vlang/v` source build in them.
- Imports spell the short name (`import blip.machine`, used as
  `machine.…`); builds pass `-path 'vlib|@vlib'` so the compiler finds this
  repo's own `vlib/`. Stock 0.5.2 has no project-local `vlib.` lookup --
  `import vlib.blip.*` finds the files but binds nothing, which read as a
  wall of `unknown function` naming files that exist. The CLI entry moved
  from `blip.v` to `main.v` for the same reason (a root file colliding with
  the `blip` module name breaks resolution).
- Stock-0.5.2 codegen, each verified with a minimal probe before working
  around it (see roadmap §7.3): `iface as &T` on an interface holding a
  `&T` panics, so the `as_*` accessors narrow with `is &T` (a helper for
  the string case); `.str()` on a `!`-unwrap or `or`-default emits
  unlinkable `str_intp` calls, so tests bind first; `json2` does not exist,
  so the LSP uses classic `json` and `tools/genprims.vsh` parses
  `v ast -p` with its own 100-line JSON reader for the 0.5.2 shape
  (`ast_type`/`short_name`/`return_type`/`params`); `recover()` does not
  exist, so the drive `defer`/`recover` net is gone and every accessor,
  prim, and machine path returns `!T` with arity/bounds guards instead.
- `tools/genprims.vsh --check` passes against the release vlib (8 math
  prims); all 21 suites, `reader_probe` on all examples, the server, the
  clib shared library plus its C smoke test, and `blip test` on the
  examples are green on the release build. (Pre-existing, out of scope:
  `blip test examples/07_config.lip` reports 5 table-order mismatches --
  the printer sorts keys while the expectations list insertion order, on
  master-identical code.)

### C embedding library: `clib/` ships a stable C ABI

- `clib/blip.h` is the whole surface: opaque `BlipInterp*`, string in,
  string out (`blip_new/free/eval/load/call/set_limits/output/restrict/
  version/free_str`). Strings out are `malloc` copies the caller frees with
  `blip_free_str`; nothing else may be freed. V strings never cross: the
  wrapper borrows with `cstring_to_vstring` and copies out with `memcpy`.
- `clib/blip.v` implements it over `vlib/blip/embed` with a capture host
  (prints buffered, real-FS loads, no stdin), so C hosts get per-interp
  output and no stdout pollution. Prelude is `$embed_file`'d: no data file
  to ship.
- `clib/example_eval.c` is the worked example and the gate: eval, call,
  print capture + drain, file load, error text, sandbox (`restrict_to`
  drops 130 prims incl. `read-file`), limits. Exits non-zero on any wrong
  answer; CI greps `clib smoke: all checks passed`.
- `.github/workflows/clib.yml` builds `libblip.so` / `blip.dll` (+ import
  lib from `clib/blip.def`) and runs the smoke on ubuntu + windows on every
  push/PR. `release.yml` gains a `clib` job packaging
  `blip-clib-linux.tar.gz` / `blip-clib-windows.zip` (header, library,
  example, fixture, `docs/c-lib.md`) into the tag release.
- Quirks found by measurement: `v -shared -cc gcc` writes the PE image name
  as `out.exe`, so Windows always links through an import library built
  from `clib/blip.def` (`dlltool` for MinGW, `lib /def` for MSVC); MSVC
  output has no such quirk. Returning V string memory to `free` corrupts
  the heap at exit -- hence the `malloc`+`memcpy` out-copy.
- Gates: the C smoke on both OSes in `clib.yml`; guide in `docs/c-lib.md`,
  V-side in `docs/embedding.md`.

### Runtime value provenance

- Values retain source filenames, line/column positions and byte spans through
  bindings, calls, collection access and loads. Computed values identify the
  expression that produced them; quoted children retain their own spans.
- `(source-location value)` exposes locations as data, with an optional
  `Value.source_location()` API for V hosts. Named reader input and generated
  syntax keep filenames stable across later evaluations.
- Gate: `tests/provenance.v`, now included in CI.


### Scheme compatibility: named let, make-vector, equal?

- R7RS named let: `(let NAME ((v init) ...) body...)` expands to
  `((letrec ((NAME (lambda (v ...) body...))) NAME) init ...)`, so the
  inits see the outer scope (not NAME, not each other) and the recursive
  call is a real tail call. It used to read as the `(let NAME VALUE ...)`
  shorthand and die with `unbound identifier: i`. Named let wins only when
  the second form is a PAREN list of `(symbol expr)` pairs; `(let x (+ 1 2)
  ...)` and `(let m [[1 2] [3 4]] ...)` keep the shorthand meaning.
- Caveat, unchanged by this: `loop` is blip's own counting-loop special
  form, so the R7RS idiom `(let loop (...) (loop ...))` still parses the
  body call as that form. Use another name (`lp`, `iter`, `next`).
- The JS emitter refuses named let by name, like `loop` and `dotimes`,
  instead of mis-emitting it as the shorthand.
- `(make-vector k [fill])`, fill defaulting to 0 as in Racket.
  `programs/brainfuck.lip`'s `make-tape` is now that one call instead of
  `(vector)` plus 30000 `array-push!`es.
- `(equal? a b)`: structural equality under its Scheme name. `lib/std.lip`
  no longer uses `=` on symbols and strings, and tests nil with `nil?`
  rather than `(= x nil)` -- the first step toward a numeric-only `=`.
- Gates: `tests/binding_forms.v` (named let scoping, tail calls, shorthand
  kept, make-vector, equal?), `tests/emit_js.v` (named let refused by name).

### Website v2: real pages, rendered by blip itself

- `site/build.lip` now renders Markdown to HTML through
  `programs/markdown.lip` (`require` + `md-render`), so the same renderer
  `tests/programs_run.v` checks is the one the site ships. Pages no longer
  show raw `#` markers.
- `programs/markdown.lip` grew fence awareness: ``` opens `<pre><code>`
  and closes it, fenced lines render verbatim and HTML-escaped, and an
  unclosed fence still closes at end of input. Two new asserts pin it;
  the old ones are untouched.
- That exposed a real bug: `resolve_path` returned `.`-prefixed requires
  as-is (cwd-relative), contradicting the documented file-relative
  guarantee in `examples/06_modules.lip`. Both copies (machine and emit)
  now join against the requiring file and lexically clean `.`/`..`
  (`machine.clean_path`, covered by three new `tests/unit.v` cases).
- The same fix closed a latent `tests/api_coverage.v` failure: `veb_route`
  was never named in the corpus, which CI's `^FAIL` grep cannot see
  (`1 FAILURE(S)` matches neither pattern). `tests/veb_bridge.v` now
  re-registers a handler from V, engaging it for real.
- `site/`: new layout shell + minimal light/dark stylesheet, three written
  pages (index/about/getting-started), full titles. `programs/veb_server.v`
  renders the same sources through the same template, with an `<h1>` check
  so served and deployed pages cannot drift.
- `blip help` lists every subcommand (`emit-js`, `build`, `fmt`, `doc`,
  `lint`/`vet` were missing). Design-doc table corrected: numerics are
  int/float only, callables are keywords (both pinned by tests).
- Gate: the whole battery with zero `FAIL` lines, `genprims --check`
  current, `v fmt -l` clean on every touched `.v` file, and the deployed
  pages re-verified after the push.

### Repo audit: dead files removed, `build.lip` canonical everywhere

- Deleted 11 unreferenced files: `tools/bf1–6.lip`, `tools/vw.lip`
  (ad-hoc probes), `tools/balance.v` (one-off brace counter),
  `tools/kont_struct.v` (continuation design spike, superseded),
  `tools/sitegen.v` (16-language V generator, superseded), and
  `site/index.html` (hand-written page nothing deploys or reads).
  A repo-wide grep confirms zero references to each.
- `release.yml` no longer builds the release site tarball with `sitegen` —
  it runs `./dist/blip-linux run site/build.lip` like `pages.yml` does, so
  releases and the live site carry the same website. Previously the two
  workflows generated different sites.
- Docs updated to match: `README.md`, `CONTRIBUTING.md` (website sections),
  `.gitignore`/`.dockerignore` comments, `AGENTS.md` repo map, roadmap
  P5 status and housekeeping notes, `p5-veb-bridge.md` work order.
- Gate: full battery with zero `FAIL` lines, `genprims --check` green,
  and the removed files verified absent from `git ls-files`.

### Compiler sync: vlang/v master `6dd8bb8` (2026-10-28), was `0137eb5`

- The pin moved 1321 commits forward (2026-10-02 → 2026-10-28), in every place
  the pin lives: `ci.yml`, `pages.yml`, `release.yml`, both root installers,
  both `site/` installer copies, and the three Dockerfiles. `VC_COMMIT` moved
  with it to the newest vc snapshot within a day of the V pin (`0027130e`,
  generated 2026-10-29) — the vc-unpinned-at-HEAD failure mode documented in
  ci.yml — and the V-at-`6dd8bb8` + vc-at-`0027130e` bootstrap was performed
  locally before the pair was recorded, so CI's build step is known to work,
  not assumed.
- What the new compiler rejected: three checker strictnesses, all in the
  emitter (`vlib/blip/emit/mod.v`), all implicit before, all errors now.
  (1) `Emitter.node` returned `&Datum` from a `reader.Datum`-returning fn —
  the checker now demands the dereference spelled out, `return *e.arena.node(id)`.
  (2)(3) `Emitter.arena` is a `&reader.Arena` but was initialized from the value
  field `res.arena` at both construction sites ("reference field must be
  initialized with reference") — now `&res.arena` explicitly.
- Everything else survived the 1321-commit jump: the generated prims' body is
  byte-identical — regeneration changed only the `gen_math.v` stamp line — so
  the math binding's contract with the vlib it was read from did not drift,
  and `tools/genprims.vsh --check` passes against the new pin.
- Gate: the whole battery — `tail_calls`, `non_tail`, `loop_forms`,
  `binding_forms`, `embedding`, `repl_golden`, `examples_run`, `programs_run`,
  `genprims`, `unit` (its `install_pins` check fails if the pin and the
  installers ever disagree), `api_coverage`, `emit_js`, `lsp`, `hostile`,
  `multi_use`, `value_to_datum`, `macros_gate`, plus `reader_probe` on
  `examples/*.lip` — with zero `FAIL` lines, and the `--check` above.

### `(defined? name)` — ask whether a var exists, as a special form

- There was no way to ask "is this name bound here?" without triggering the
  error the question exists to avoid: evaluating the name is exactly what turns
  "is this defined?" into "unbound identifier: name". `(defined? nope)` now
  answers `#f`, `(defined? d)` answers `#t` for a name `define`, `def`, a
  `let`/parameter binding — anything a bare reference resolves to — would find.
  The quoted spelling `(defined? 'nope)` compiles identically.
- A primitive cannot do this: the check is a lookup in the machine's CURRENT
  environment, and a prim never sees the machine (prims/mod.v takes no
  machine on purpose). So it is a special form, `eval_defined` in
  machine/mod.v, routing through the same `m.envs.lookup` a bare-symbol
  evaluation runs before it reports `unbound identifier`.
- The emitter gets it too, or the prelude/program gate on "refused by name"
  would reject every program that uses it: `defined_probe` compiles the name to
  `(typeof X !== 'undefined')` — `typeof` being the one construct JavaScript
  allows on a possibly-absent identifier — resolving the identifier the same
  way `symbol()` does, so the probe agrees with what the emitted program itself
  would answer by referencing the name. The stated divergence: `typeof` on a
  hoisted `function` declaration says "bound" before the declaration has run,
  where the machine says unbound until `define` proceeds — code in textual
  order does not disagree.
- Gate: `tests/binding_forms.v` gains the scope-sensitive section — unbound is
  `#f`, a global/function/prim/quoted spelling is `#t`, and the same name that
  was `#t` inside a `let` answers `#f` after it closes, which is the assertion
  the old `(set! a nil)`-style leaks would have failed — and `tests/emit_js.v`
  runs the same five snippets on both engines.

### `array-append!` — append one array onto another, in the prelude

- Arrays were mutable one value at a time: `array-push!` takes a single value,
  so appending a whole array meant a hand-rolled index loop at every call site
  (programs/json.lip and pratt.lip each carry their own). `lib/std.lip` now
  ships `(array-append! dst src)`: a wrapper that pushes every element of `src`
  onto `dst` in order and returns `dst`, over an index carried by a small
  tail-recursive helper, `array-append!-from`.
- Deliberately ordinary blip rather than a prim, and tail recursion rather than
  a `loop` form: the prelude is also compiled by the JS emitter, which refuses
  `loop` by name — a prelude the backend cannot compile would block every
  emitted program. Tail calls are so real in blip (`kont=0`) that this is also
  the loop form the language actually optimizes; and because every prim here
  crosses the interpreter once per value, `array-push!` stays the loop's body,
  which is exactly the shape the wrapper was meant to give the feature.
- Gate: `examples/02_data.lip` — the spec — gained the call plus an `assert`
  that `=` compares the mutated array contents, so `examples_run` fails without
  the prelude function; `emit_js` compiles the same file through the backend,
  which now also compiles the prelude's new definitions.

### CI and the Docker images now pass -d use_bundled_libgc to Makefile

- The `make -f Makefile v` step used the wrong static library lookup path:
  `thirdparty/tcc/lib/libgc.a`. The CI runner and Docker images installed
  libgc-dev (gcc's bundled Boehm GC) via system package managers but V looked
  in tcc's lib directory. Passing `-d use_bundled_libgc` to Makefile's VFLAGS
  tells V to build Boehm GC from the source in `thirdparty/libgc`, which is
  the expected workflow and no longer requires system libgc at a wrong path.
  Both the `test` job and the `docker-images` job now get past the "Build V"
  step.

### CI: the real Build V failure was an unquoted VFLAGS — `option '-d' requires a value`

- Three green-looking-error CI runs (`#15`, `#16`, and the pre-#17 logs) all
  said only `make: *** [Makefile:33: v] Error 1`, since swallowed. The
  `build.log` diagnostic from the previous entry captured the last line
  before the death: `option '-d' requires a value`. `make
  -f Makefile v VFLAGS=-d use_bundled_libgc` parses as *`VFLAGS` = `-d`,
  plus a second goal named `use_bundled_libgc`* — so the `v` target ran with
  a valueless `-d` and V refused it. The Dockerfiles have always quoted the
  assignment (`VFLAGS="-d use_bundled_libgc"`) and pass this exact line.
- Fixed by quoting in `ci.yml`. Also fixed there (pre-existing, found while
  reading the step closely): the `mkdir -p`/`libgc.a` copy used a
  `v/thirdparty/...` prefix *after* `cd v`, landing the copy in the
  nonexistent `v/v/thirdparty/...`; all three Dockerfiles had the same
  wrong prefix. Now relative to the checkout, with a comment on why.
- CI now builds and runs three more gates: `multi_use`, `value_to_datum`,
  `macros_gate` — previously run by hand only, which made the docs' suite
  lists lie about what was actually enforced.
- Fixed (see the `git-minimal` entry at the top of this file): the collision
  was the `nixos/nix:latest` base image's own `git-minimal` in its default
  profile versus the requested `nixpkgs.git` — version-skewed because the
  profile entry predates `nix-channel --update`. The Dockerfile now evicts
  it, guarded, before installing. The Alpine and Debian images were already
  deep into the V build.

### Generated prims were read from a different V build (`gen_math.v` header hash)

- `tools/genprims.vsh --check` failed: the committed
  `vlib/blip/prims/gen_math.v` declared `generated ... at V 0.5.2 abcebfc`,
  while the pinned compiler's vlib math module hashes `dd6834e`. Both builds
  self-report `V 0.5.2` — the exact trap §7.1a documents about pinning
  commits instead of version strings. The only diff the regeneration
  produced is the header hash, no semantics; regenerated and committed.
- What the runner's check then exposed: the shelling-out habit went deeper
  than the stamp. Both `v version` (the stamp) and `v ast -p` (the
  signatures) called bare `v` — whichever build was on PATH. Locally that
  was a release install of another commit, so "regenerated at the pin"
  above was true of the version string and false about the compiler run.
  Fixed on both axes: the tool now uses `@VEXE` — the compiler actually
  running the script — for both calls, and `--check` strips the header
  stamp before comparing, so a check compares generated CONTENT, not the
  birthstamp of whichever build's PATH won.
- Both directions proven against the regenerated file: corrupting only the
  header stamp passes; corrupting a body line (`math.floor(a0) + 1.0`)
  fails with `stale`. An earlier own-goal caught on the way: an `${...}`
  interpolation with a nested `'`-quoted literal turned `strip_stamp` into
  a same-string tautology on both sides and the check accepted real
  corruption; rewritten as plain concatenation and the controls re-run.

### Three suites were green on Windows and blind on POSIX (runner-exposed)

- The runner's "Run the suites" step reached suites CI had never actually
  executed before the Build V fix, and three dependencies on the operator's
  machine fell over:
  - `emit_js` and the `unit` serve check shelled out to bare `blip`. cmd
    searches the current directory, so Windows runs found `blip.exe`;
    POSIX `sh` does not, so the runner died with `sh: 1: blip: not found`,
    exit 127. In `emit_js` this was worse than fast: for the example
    comparisons BOTH engines then failed with the identical error string
    and compared EQUAL — a suite that passes by comparing two identical
    failures. Both now resolve `./blip` (or `blip.exe`) the way CI builds
    it, next to the test binaries.
  - `programs/config.lip` built its demo path from `(env "TEMP")`, a
    Windows convention. Unset on the runner, `string-append` got `nil`.
    Fixed with `nil?` tests over TEMP/TMP falling back to `/tmp`. A first
    attempt used the Ruby idiom `(or (env "TEMP") fallback)` and FAILED
    the same way on a reproduced runner: blip's truthiness is R5RS-strict —
    only `#f` is false — so nil is TRUE and `or` hands it back instead of
    falling through. `or` itself is correct (proven with `#f` and a
    side-effect probe: `(or #f 2 3)` is `2`, the `3` never evaluates); the
    idiom was wrong, and it is now gated: five truthiness checks in
    `tests/binding_forms.v`, including `(or nil 2)` ➜ `nil`.
- Gates: `tests/emit_js.v` (20/20), `tests/unit.v` (174 checks incl.
  `serve answered on stdout => 124 bytes`), `tests/programs_run.v`
  (`config ok` with TEMP set AND unset),
  `tests/binding_forms.v` (94 checks, five of them new).

### Macros: `value → AST` for pure shapes; the embedded machine built and gated

- `docs/macros-design.md` called this work "deferred, no code changes"; that
  stopped being true. `vlib/blip/value_to_datum.v` now converts the eleven
  pure shapes (nil, booleans, integer, float, string, symbol, keyword,
  empty list, pairs and chains, vectors) back into `NodeId`s and refuses the
  complex ones (table, closure, primitive...) with a returned error, in line
  with the errors-as-values rule rather than a panic.
- Option 1 from the memo — embedded machine at emit time — exists as
  `vlib/blip/emit/macro_embed.v` (`expand_macro_at_embed`): a fresh
  standalone machine, source in, expanded `Value` converted back to AST.
- Neither is wired into `emit/mod.v`'s dispatch, so `defmacro` / `macex` /
  `macex1` REMAIN in `unsupported_forms` and `05_pipelines` remains refused
  by name (emit-js: 5 run, 1 refused — unchanged). An earlier edit removed
  them from the list during stub work; that edit was reverted before it
  could merge, because with no emit-time consumer a `defmacro` name falls
  through to the ordinary call path and emits `defmacro(...)` as JS —
  accepted, no output, the silent-green failure the backend gate exists to
  catch.
- Gates: `tests/macros_gate.v` (which started life as a stub that printed
  `FAIL` unconditionally, per the no-code-without-a-failing-gate rule, and
  now exercises 13 real checks) and `tests/value_to_datum.v`.

### Reading and writing configuration: `read-file`, `write-file`, `file-exists?`, `env` (`programs/config.lip`)

- blip had no way to touch the filesystem or the environment, so a "config
  language" could not read a config file. Four hand-written primitives land
  in `vlib/blip/prims/mod.v`: `read-file` and `write-file` answer Result
  values (`(ok ...)` / `(err ...)`), so a missing file is a value that
  composes with `use` rather than an abort; `file-exists?` is a boolean;
  `env` returns the variable's value or nil when it is unset.
- `programs/config.lip` exercises all four end to end: it writes a small
  key: value file, reads it back, folds the lines into a table, reports each
  value, and prints `config ok`. Registered in `tests/programs_run.v`.

### Hostile input is an error, not a process death (`tests/hostile.v`)

- The promise "errors as values" had a hole every wrong call fell through:
  V's **assert** is not recoverable, so `(car)`, `(format 42 "~a")`,
  `({:a 1} 5)`, `(raise (err 42))`, and nine more measured wrong calls
  printed `V panic:` -- or died with an index-out-of-range -- and took the
  whole `blip run` process down. A configuration language has one job above
  all: a config file that says something wrong must be able to say it as an
  error and let the user fix it, never abort a build/REPL.
- The fix has two walls and a gate. The `Value` accessors
  (`as_string/as_pair/as_vector/as_table/as_struct/as_closure/as_int/...`)
  now check with a RECOVERABLE `panic(...)` that names the accessor and the
  tag it met -- V assertions kill the process and no defer can intercept
  them, which is the measured fact this is built on. And `drive`, the one
  funnel every evaluation flows through, carries a `defer`/`recover` safety
  net exactly one frame deep: a panic anywhere inside the machine becomes
  `error: internal error: as_table: called on a integer, not a table`
  through the same source-context decoration every other machine error
  gets. The net lives NOWHERE ELSE, so the reader, the emitter, and the
  suites that call step functions directly still die loudly, and a
  machinery bug above the boundary is not hidden behind a recovered value.
- The gate is `tests/hostile.v`: 38 hostile sources + 4 CLI misuse cases,
  one child process per case (an in-process probe would die at the first
  panic and never name the culprit), asserting no crash exit code and no
  `V panic` in the output. 12/38 crashed when it was written; all 43 pass
  now. Registered in ci.yml.
- One CLI case, deliberately not a machine matter: `blip frobnicate`
  (neither subcommand nor file) said "cannot read frobnicate" and exited 1;
  it now names both readings and exits 2. The `blip file.lip` shorthand
  still runs files without `blip run`.

### The install pins the compiler, like CI does

- `install.sh` and `install.ps1` (and the `site/` copies the website hands
  out) built V from `git clone https://github.com/vlang/v` at whatever HEAD
  was that morning. That is the same unpinned-Makefile hazard CI documented
  and fixed in ci.yml, moved to the user's machine: between the pin
  `0137eb5` and upstream master sit 1123 commits, and somewhere in there the
  checker rejects source that the pinned compiler accepts -- so the install
  works on Friday and fails on Monday, with nothing in either repo to blame.
- Both scripts now build V and vc at exactly the pair ci.yml pins
  (`V_COMMIT` / `VC_COMMIT`), record the pin in a marker file so a re-run
  does not rebuild what is already right, fail fast with per-platform
  guidance when no C compiler is installed, and locate `blip`-relative things
  the same way CI does. The two pins now appear in four files; the gate
  `tests/unit.v install_pins` reads ci.yml and all four scripts and fails on
  any of them going missing or unpinned.

### The JavaScript backend, measured example by example (`blip emit-js`)

- The bar is not "it emits" -- it is that the emitted JavaScript, run on
  node, prints the SAME bytes as `blip run` on the same source. Each new
  form lands only with that comparison, because the previous failure mode
  was acceptance with no output: a green run that means nothing.
- `02_data.lip` is the first example the backend reproduces byte for byte:
  `(1 "two" :three)`, `[1 2 3]`, `{:a 1 :b [2 3]}`. It needed the table,
  array and buffer literals; `list`/`append` and the data batch
  (`array-length`, `array-ref`, `array-set!`, `array-push!`, `put!`,
  `string-split`, `string-trim`, `string-index-of`, `take`); the type
  predicates; `format`; `has-key?`; `string->number`/`number->string`;
  and two rules the emitter had no spelling for -- a KEYWORD in call
  position is a lookup (`(:a {:a 1})`, not a call to a string), and a
  keyword inside quoted data stays a keyword, not a string.
- `->`/`->>`/`|>` thread through `tramp` steps, and an inner thread
  splices into the outer one instead of nesting; `as->` and `cond->` are
  refused by name rather than emitted wrong. `match` handles literals,
  `_` and bare-symbol binding; `struct`, `even?`/`odd?` and tagged
  vectors (so the printer keeps `[1 2 3]` and `(1 2 3)` apart) are in.
- `form()` no longer spells out a call a second time: the statement path
  delegates to `application()`, so a callee routing fix cannot apply to
  expressions and miss statements -- which is exactly how the keyword
  lookup broke in one position and not the other.
`