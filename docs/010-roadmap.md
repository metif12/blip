# blip roadmap: embedding, REPL, and the self-hosted website

Status: proposed. Written before the interpreter runs all six example programs,
so it records intent, not achievement.

## 1. Naming

Decision (2026-10-29): keep `blip`. The working name stays; no rename to
Vlam, Vexpr, or Vela. The recommendation below is superseded and the rename
line in §6 is dropped.

- Four letters, no vowel clusters, unambiguous to pronounce.
- Names the one idea the project is actually about: closures with real tail
  calls.
- `vlib/vlam`, `vlam.v`, `blip` -> `vlam` is a mechanical rename, and doing it
  now costs one commit rather than a public rename later.

Alternatives, in order: **Vexpr** (V + expression, more descriptive, less
memorable), **Blip** (keep, zero cost), **Vela** (prettier, says nothing about
Lisp).

The rename touches `v.mod`, `vlib/blip/**`, `main.v`, `README.md`,
`docs/000-blip-design.md`, and every `import blip.*`. Nothing in the design
depends on the current spelling.

## 2. Embedding: can blip be embedded, and what does it take?

Yes, and it is closer than it looks. The machine is already a library rather than
a program:

- `vlib/blip/machine` holds no global state. Everything lives on `Machine`.
- `reader.read_all(src) !ReadResult` and `machine.run(forms) !Value` are the only
  entry points.
- `Machine.max_steps` and `Machine.max_kont` are fields, so a host can bound
  untrusted code.
- `Machine.out []string` already collects `print` output instead of writing to
  stdout, which is exactly what an embedder needs.

What is still missing, in the order it blocks real use:

1. **Stop panicking.** This is the blocker. `call_closure` panics on an arity
   mismatch, `apply_all` panics when the callee is not a function, and
   `transform_dotimes` panics on a bad loop variable. A panic unwinds through
   the host's stack and kills the host process. Every one of these must become a
   returned `MachineError`. An embedded interpreter that can take down the
   process that embedded it is not embeddable.
2. **A host interface.** blip needs `print`, `read-line`, and `load` from its
   embedder rather than from `os`. Define
   ```v
   pub interface Host {
       host_print(s string)
       host_read_line() ?string
       host_load(path string) !string
       host_write(s string)
   }
   ```
   with `ConsoleHost` as the default. This is what makes the REPL and the tests
   possible without spawning a process.
3. **One-call evaluation.** `run_str(src string) !Value` that parses and evaluates
   in a single call, so an embedder does not have to hold an `Arena` alive.
4. **Many sources, one machine.** `use` needs to load and evaluate a file into
   the *running* machine, not a fresh one, or definitions cannot cross a module
   boundary.
5. **Host-registered primitives.** `m.prims['http-get'] = my_fn` already works
   structurally; it needs a typed wrapper and a documented contract.

### Embedding from Lua, specifically

V has no Lua binding in the standard library, so the route is the C FFI. Bind
`lua_State*`, then register one C-callable function:

```c
int blip_eval(lua_State *L) {
    // arg 1: source string, arg 2: opaque *BlipInterp
    // push (ok, value_or_error_message) and return 2
}
```

Practical consequences to plan for:

- blip values must cross into Lua as Lua values. Table this explicitly; the
  honest mapping is number/string/bool/nil directly, lists as Lua tables,
  closures as functions that re-enter the interpreter (with a step budget, or a
  Lua coroutine per call).
- Errors must arrive as Lua errors, not panics. This is the same fix as (1).
- The REPL's `,t` load facility becomes the embedding test: a Lua script that
  drives blip and a blip script that drives Lua should exercise the same
  surface.

## 3. REPL

`blip` with no arguments starts a REPL. Without arguments is the right default:
the CLI already requires a file, so bare `blip` is free.

Requirements:

- **One persistent machine.** Definitions must accumulate across lines, which the
  `run(forms)` shape already allows but nothing currently exercises.
- **Multi-line input.** Buffer until the paren/bracket/brace depth returns to
  zero and no reader string is open. The reader already knows how to report that
  it needs more input; expose it as a distinct "incomplete" result rather than an
  error, so the REPL can keep reading.
- **Error recovery.** A failed form must not end the session. This forces the
  no-panic rule from section 2 before the REPL is worth having.
- **Load and reload.** `,l path.lip` evaluates a file into the current machine;
  `,r` reloads the last file. This is how you iterate on a program without
  restarting.
- **History on the command line**, not in the interpreter, so it works when stdin
  is a pipe.
- **Golden tests.** The REPL must be testable without a terminal: pipe a script
  into stdin, compare stdout to a fixture. That is only possible once reading
  goes through `Host.host_read_line`.
- **A useful prompt.** Show the current namespace depth so a stuck paren is
  obvious: `blip:1> ` becomes `blip:2> ` while a form is open.

## 4. Real programs worth writing in blip

Ordered by what each one proves. The point is not the program, it is the part of
the language it forces into existence.

| Program | What it forces into existence | Size |
| --- | --- | --- |
| Brainfuck interpreter | Embedding: a blip program driving another machine | ~60 lines |
| JSON parse + emit | `Result`, error propagation, strings, recursion | ~200 lines |
| CSV to table | vectors, tables, destructuring, file I/O | ~120 lines |
| Markdown to HTML | lists, higher-order functions, string building | ~250 lines |
| Pratt parser for a toy language | `match*`, structs, mutual recursion | ~400 lines |
| Commit-message linter | real I/O, exit codes, a CLI shape worth copying | ~150 lines |
| **The blip website generator** | the whole language plus the veb bridge | the final phase |

The Brainfuck interpreter is first on purpose: it is the smallest program that
requires the interpreter to start another interpreter, so it is the honest test
of section 2. If blip can run a Brainfuck interpreter, it can be embedded.

The commit-message linter is on the list because it is the first program anyone
would actually install, and a language nobody runs is not a language.

## 5. Final phase: the website, written in blip, exposing vlib so veb works

Target: the project website is generated by blip programs, served through V's
`veb` templates and router, with blip able to register handlers that veb routes
to. The site is then both the documentation and the proof.

The hard part is the bridge, and it should be stated precisely. `veb` is a
V-native template-and-routing library: it wants V `fn` values with V signatures.
blip wants its own closures over `[]blip.Value`. Two options:

1. **blip calls veb** (easy, one direction). blip programs get
   `veb.html.escape`, `veb.render`, and friends as primitives. The site logic is
   blip; the templates stay `.html` files handled by veb. This gets the site
   running quickly and is the right first step.
2. **veb calls blip** (hard, the other direction). A blip closure becomes a veb
   handler. Requires a trampoline: keep a machine parked with a continuation that
   is waiting to receive the request value, and hand veb a V function that
   resumes it. This is real green continuations, and it is the interesting half.

Do (1) first and ship the site. Then attempt (2) behind an adapter, because (2)
is where the embedding story is actually proven: if a V HTTP server can route a
request into a blip closure and get a response back, blip is embedded in the
strongest sense available.

Status (2026-10-31): direction 1 is shipped — `site/build.lip` generates the
site from `site/content/*.md` through `site/layout.html`, deployed by
`pages.yml`; direction 2 is proven by the `programs/veb_server.v` gate, which
routes three requests through blip handlers using the same template.

### Site structure

```
site/
  build.lip          entry point: reads content, emits pages
  content/*.md       pages, one file per route
  layout.html        veb template
  vlib/blip/host/    the veb bridge (section 2 + option 1)
.github/workflows/pages.yml
```

The site must satisfy the same bar as the interpreter: no dead links, no
placeholder text, and every code sample on it actually run by CI. A language
site whose examples do not run is the most common way a language project dies.

## 6. Ordering

1. No panics anywhere; errors are values.
2. `Host` interface, `run_str`, multi-source `use`.
3. REPL, with golden tests.
4. `match`, `match*`, structs, modules - the rest of the examples.
5. Brainfuck interpreter, then JSON - the embedding proof.
6. (Dropped 2026-10-29: no rename to Vlam; `blip` stays.)
7. Website: blip calls veb (option 1), generate and deploy.
8. veb calls blip (option 2), if the continuation work is worth it.
9. Make the repository public at step 7, not before: the site should exist
   before the URL does.
10. CLI steps that are already honest (`version`, `help`, `run`, `test`,
    `new`): cheap, alongside everything. See section 9.
11. Language server (diagnostics first) and VS Code extension (grammar,
    client, snippets): the last phase before WASM. See section 8.
12. WASM backend, with `blip build` and a client-side playground as its
    proof; `fmt`/`vet`/`doc` as their dependencies land.

### 6.1 The plan

Section 6 is the order; this is the same order as trackable phases. Each phase
names its gate -- the command or suite that says it is done. No phase is marked
done here; gates are.

| Phase | Goal | Gate |
|---|---|---|
| P0 naming | one name everywhere | `blip` in `v.mod`, `vlib/blip/`, `main.v`, every import |
| P1 embedding core | no panics; `Host`, `run_str`, multi-source `use` | new V tests proving each, plus `tests/embedding.v` |
| P2 REPL | persistent machine, multiline input, `,l`/`,r`, golden tests | `tests/repl_golden.v` with zero `FAIL` |
| P3 language | `match`, `match*`, structs, modules; six examples run | `tests/examples_run.v` markers, `tests/binding_forms.v` |
| P4 proof programs | brainfuck, then json | `tests/programs_run.v` markers |
| P5 website, direction 1 | blip calls veb; generated, deployed, every sample run by CI | pages deploy with no dead links or placeholder text |
| P6 tooling | `version`, `help`, `run`, `test`, `lsp`, `new` | each section-9 subcommand exercised; `tools/genprims.vsh --check` green |
| P7 editor | diagnostics-first server, then grammar/client/snippets | stdio-driven fixtures agreeing with `blip run` (§8.3) |
| P8 veb calls blip, then WASM | green continuations behind an adapter; `blip build` emitting `.wasm` | client-side playground as proof |

Rule for advancing: the gate runs green before the next phase starts, and the
phase's section in this document is updated in the same commit.

## 7. Periodic work

Nothing in this section is a deliverable. All of it is upkeep, and all of it is
the kind of work that gets skipped until the day it turns into an incident. The
cadences are deliberately conservative: this project has one contributor and no
users, so the risk is wasted effort, not missed SLAs.

### 7.1 Syncing against a new V — monthly, and on every V release

This is the highest-value recurring task and the one most likely to break
silently.

**Why it is delicate.** The project targets stock V **0.5.3** (the official
release, `V 0.5.3 c53fad0`) -- not vlang/v master, which reports a nearby
version string for a different compiler while resolving modules differently.
A new release can change vlib signatures the generated prims bind, resolve
modules differently, or miscompile a construct this project relies on.
DATED 2026-11-13 (verified on 0.5.2, still worked around): the 0.5.2 release
miscompiles `iface as &T` for an interface holding a `&T` (panics with
"cannot cast `unknown`", while dispatch and `as T` work), miscompiles field
access and rebinding on the narrowed value of `is &T`, and emits references
to `str_intp` helpers for `.str()` called directly on a `!`-unwrap that do
not link. `vlib/blip/mod.v` (smart-cast accessors plus a helper for the
string case), `tools/genprims.vsh` (`x.json2` on 0.5.2, top-level `json2`
on 0.5.3 -- the pinned release is the only `json2` that matters), and the
test files (bind-before-`.str()`) all work around this. Re-verify each
workaround with a minimal probe before removing it; see §7.3.

**Procedure.**

1. Download the release archive for the new version (see `.github/workflows/ci.yml`
   for the URLs) and confirm `v version` reports it. Do not build master:
   a master build reports a nearby version string for a different compiler.
2. Bump `V_VERSION` in `.github/workflows/ci.yml` (and the copies in
   `clib.yml`, `release.yml`, `pages.yml`, the Dockerfiles, and both
   install scripts -- grep for the old version, all of them move together).
3. Run the suites **locally** against the new compiler before trusting CI:

    ```sh
    v -cc gcc -path 'vlib|@vlib' -o tools\tail.exe tests\tail_calls.v       && .\tools\tail.exe
    v -cc gcc -path 'vlib|@vlib' -o tools\nt.exe   tests\non_tail.v         && .\tools\nt.exe
    v -cc gcc -path 'vlib|@vlib' -o tools\lf.exe   tests\loop_forms.v      && .\tools\lf.exe
    v -cc gcc -path 'vlib|@vlib' -o reader_probe.exe reader_probe.v        && .\reader_probe.exe examples\*.blip
    v -cc gcc -path 'vlib|@vlib' -o blip.exe main.v
    ```

   Local first, deliberately: a compiler change that breaks the build should be
   diagnosed where it reproduces, not through a CI log.
4. Re-run the prims generator and review what moved:

    ```sh
    v -path 'vlib|@vlib' run tools\genprims.vsh
    ```

    A new compiler means a new vlib, and the generator reads vlib's
    signatures straight out of it. Any rename, reorganization, or
    signature change fails here first -- that failure is the sync signal,
    not build noise. Read the "convertible but not allowlisted" report for
    newly bindable functions, bless or skip each one, and commit the
    regenerated `vlib/blip/prims/gen_*.v` files in the same change as the
    `V_VERSION` bump so the binding and the compiler it was read from never
    drift apart. CI runs the same script with `--check` and refuses a tree
    whose generated files do not match its compiler.
5. Re-run the probes in `src/`, which are the regression net for the
   representation decisions (section 7.2).
6. If `-cc gcc` is no longer required, say so in the README and in every
   workflow at the same time. Those places drifting apart is how a
   "works on my machine" bug gets shipped.
7. Record anything surprising in `~/.config/opencode/lessons.md`. The module
   resolution difference above cost four CI runs to characterise and is worth
   one line for the next session.

**Also check when V moves:** the `-cc gcc` requirement, `NodeId` codegen
(section 7.3), the `voidptr`-is-not-a-GC-root finding, whether a new
`os.execute`/`os.system` deprecation has become an error (0.5.3 only warns;
the tree uses `os.exec`/`os.Process` throughout), and any new `$if` strictness
(0.5.2 rejects unknown `$if` idents, so the tree uses `$d` with defaults).

### 7.1a Which V actually ran — check this before debugging anything else

Two things about the V installation are invisible in a passing build and very
visible in a failing one. Both have already cost CI runs here.

**The compiler is not the version.** vlang/v master and the `0.5.2` release
both printed `V 0.5.2`. The build hash after it is what distinguishes them
(`7647ce1` was the 0.5.2 release; `c53fad0` is the 0.5.3 release; anything
else is a master build resolving project modules differently). Read
`v version` in the log.

**V3 is the default since 0.5.3, with no fallback.** On 0.5.2 and earlier,
`v` on macOS, Linux and BSD tried the experimental **V3** compiler first and
*silently fell back* to the established compiler when V3 declined the program
(the two resolve module paths differently -- the whole story behind
consecutive red CI runs reporting the same "unknown function" errors on a
codebase that was fine). 0.5.3 removed the fallback (and the `-new-compiler`
flag) along with `V_MACOS_V3_NO_FALLBACK`, so every platform now exercises
the same backend. The workflows no longer set the variable; if it comes back
in a log, the runner is older than the pin.

Rule: when a build fails on files that compile locally from the same commit,
suspect the toolchain before the code, and print `v version` before reading
anything else.

### 7.2 Re-running the representation probes — with every compiler sync

`src/gc_probe.v`, `src/bench_value.v` and `src/probe_phases.v`
exist to catch the host-language facts the whole `Value`
design rests on. They are cheap and they are the only warning before a
representation change becomes a memory-corruption bug. (`src/probe_fnptr.v`
was removed 2026-12-12, superseded by the H0 harness workloads — see
`docs/bench-harness.md`.)

Treat a change in these as a design event, not a benchmark update:

| Probe | What a change means |
|---|---|
| `gc_probe.v` | the payload is no longer a GC root, or the collector changed. `Value` must be redesigned before anything else is built on it. |
| `bench_value.v` | the inline-vs-boxed trade-off has moved; re-open section M0 of `docs/000-blip-design.md`. |
| `probe_phases.v` | a pipeline phase is no longer paying for itself. |

Do **not** "fix" a probe to make it pass. These programs assert host-language
facts; when one fails, the fact changed and the code above it is what has to
move.

### 7.3 Watching for V codegen bugs — continuous

Stock V 0.5.2 miscompiles several things this codebase leans on, all found
by hitting them rather than by reading a changelog (DATED 2026-11-13, each
verified with a minimal probe before working around it):

- `for x in slice` where the element type is a type alias from another module
  emits an unresolved type name into the generated C. `vlib/blip/machine/mod.v`
  works around it with an index loop in `transform_letrec`.
- Interpolating a `[]blip.NodeId` into a string emits the same unresolved name.
  The AST-dumping probes were rewritten to avoid it.
- `iface as &T` for an interface holding a `&T` panics at run time with
  "cannot cast `unknown`", while dispatch on the same value and `as T`
  (a copy) both work. The `as_*` accessors in `vlib/blip/mod.v` narrow
  with `is &T` and return the value instead; `as_string` goes through a
  one-line helper because touching the narrowed value in the same branch
  miscompiles too (an extra indirection in the generated C).
- Calling `.str()` directly on a `!`-unwrapped or `or`-defaulted expression
  emits references to `str_intp` C helpers that do not link. Bind the
  value first, then call `.str()` on the plain binding. The test files do
  this throughout.

When any of these is fixed upstream, the workaround should be removed in the
same change that removes the comment explaining it. A workaround with no
comment becomes folklore; a comment with no workaround becomes a lie.

### 7.4 Keeping the two `vlib`s apart — continuous

There are two different things called `vlib` in this repository, and conflating
them has already cost time:

- **V's standard library**, reached as `@vlib`, which lives in the V
  installation.
- **This project's modules**, in `vlib/blip/` at the repository root, imported
  as `blip.*` with `-path 'vlib|@vlib'` pointing the compiler at the repo's
  own `vlib/` (stock V has no project-local `vlib.` lookup, so the imports
  spell the short name).

If the project is renamed (section 1), rename the directory in the same commit
that renames the module references, and update `.gitignore`, which already has a
comment explaining that `vlib/blip/` is deliberately *not* ignored. Keep that
comment accurate.

### 7.5 Keeping the known-broken list honest — every milestone

Three things were listed as failing in the README, the test suite and this
document: `let*`, rest parameters, callable keywords. All three are fixed and the
notes are gone; a list of known failures is only useful while it is true, and the
failure mode is silent — nobody reads a stale "known broken" note and concludes
the bug is fixed.

What replaced the notes is `tests/binding_forms.v`, which asserts the behaviour
rather than describing the failure. The root cause was also not what the notes
claimed. It went on for a while as a design question — `[...]` being a vector
literal in a value position and a binding group in a form position — when it was
two ordinary parser bugs:

- `transform_let_star` started its recursion at binding index 1 instead of 0, so
  it silently dropped the first binding. `(let* ([a 1] [b (+ a 1)]) b)` compiled to
  `(let ([b (+ a 1)]) b)`, and the resulting "unbound identifier: a" looks exactly
  like a scoping bug.
- `.` in a parameter list was appended as an ordinary parameter named `.`, so
  `(define (f a . r) r)` had arity 3 and `(f 1 2 3)` bound `r` to `3`.

The lesson generalises: a bug report that explains *why* a symptom appears is
usually a hypothesis, not a finding. Reproduce the symptom, then read the code
path.

So, per milestone:

1. Fix it and delete the note in the same commit. A note describing a fixed bug
   is worse than no note.
2. Re-run the suites and confirm no `FAIL` line survives.
3. Update the site. It carries the same list, in the `build.lip` output under
   `site/content/`, and it is the copy a visitor will read.
4. `docs/000-blip-design.md` claims some behaviour the machine does not yet
   have. Reconcile it with reality rather than leaving the design document as
   an aspiration that quietly diverges.

### 7.6 Housekeeping — quarterly

- **Actions versions.** The Pages run already warns that `actions/checkout@v4`,
  `actions/configure-pages@v5` and `actions/upload-artifact@v4` target Node 20
  and are being forced onto Node 24. Bump them when the majors move.
- **Prune scratch files.** `tools/*.exe`, `out*.txt` and ad-hoc `tests/dbg_*.v`
  probes accumulate during debugging. The ones that earned their place are
  `tests/non_tail.v` and `tests/loop_forms.v`; anything still named `dbg_` is
  disposable.
- **Tag milestones.** M0 through M10 in `README.md` are the release vocabulary.
  Tag the commit that satisfies each gate so the tags mean something.
- **Dependencies.** `v.mod` declares none, and that is worth keeping: every one
  added is a licence to track and a version to re-test on each V sync. If that
  changes, record why.
- **The site.** The site is generated by `site/build.lip` now, not
  hand-written. Its claims — the tail-call table, the "verified" list — are
  checked by CI against the real suite, so a number in it cannot rot
  unnoticed. Keep that property.

### 7.7 Turning this section into tracked work

This document is a checklist, not a scheduler. When more than one person
contributes, each numbered item above should become an issue, recurring on the
cadence stated, with the procedure pasted into the issue body so it survives
without this file.

## 8. Language server and VS Code extension: the last phase before WASM

An editor that reports errors as you type is what turns blip from a project
you visit into a language you use. It comes after the website and
immediately before the WASM compiler phase: the binary, the REPL, and the
site all exist by then, so the server has something to wrap, and the
playground stays server-backed until WASM removes the round trip.

Both halves are reuse, not invention. The checkouts sit next to this one
(`../vls`, `../vscode-vlang`), and what transfers is the shape, not the
analysis.

### 8.1 The server, after `vls`

`vls` is a JSON-RPC-over-stdio server in V (`main.v` owns the loop,
`lsp.v` the protocol, `handlers.v` the dispatch, `diagnostics_scheduler.v`
the debouncing). That skeleton transfers almost verbatim: framing,
capabilities negotiation, `textDocument/didOpen` + `didChange` tracking,
and `textDocument/publishDiagnostics` are protocol work, and protocol work
does not care what language is on the other side. Copy the shape,
including the test hooks -- `vls` captures outbound messages instead of
writing them, which is what makes its `lsp_test.v` and `integration_test.v`
possible without a client, the same trick the REPL golden test uses.

What does NOT transfer is a single line of analysis: `index.v` and
`expression_types.v` know V's modules, structs, and inference. blip's
analysis is its own, and it starts embarrassingly small, because the
reader already reports diagnostics with line and column (that was the
error-format work): open file -> `read_forms` -> diags become LSP
diagnostics with ranges. That alone is a useful v1. Everything after it --
hover, go-to-definition, completion -- reads data the machine already
holds (scopes, envs, arenas), and each one is a separate milestone, not
part of "the language server" as a single deliverable.

### 8.2 The extension, after `vscode-vlang`

The extension is configuration plus a client. `vscode-vlang` shows both:
`package.json` contributes `languages`, `grammars`, and `snippets`;
`syntaxes/v.tmLanguage.json` is the TextMate grammar;
`language-configuration.json` declares brackets and comments;
`src/langserver.ts` launches the server over stdio with configurable
command and args and forwards settings via `didChangeConfiguration`.

For blip: a new language id, a grammar seeded from `v.tmLanguage.json`
(S-expressions with `;`-comments and `"..."` strings are a weekend grammar
next to V's), the bracket/comment configuration copied, a client shaped
like `langserver.ts` pointing at `blip lsp` (see section 9), and a
snippets file for the special forms. Deliberately out of v1: tasks,
debugging, and coverage -- `vscode-vlang` has `vTasks.ts` and a debugger
because V needs them; blip does not, until it does.

### 8.3 The bar

The same bar as everything else: the server is driven over stdio
in-process and its diagnostics diffed against fixtures. A language server
whose errors disagree with `blip run` is worse than none, so the fixtures
and the `read_forms` diagnostics share one source of positions.

## 9. A CLI shaped like `v`'s

`main.v` dispatches one binary into subcommands, the way `cmd/v/v.v` does
(`run`, `build`, `test`, `fmt`, `vet`, `doc`, `new`, `pkg`,
`version`, `help`). What each one is, and what it waits on:

1. `version`, `help` -- mechanical. Done.
2. `run` -- kept as the default when no subcommand is
   given (bare `blip` already means the REPL). Done.
3. `test` -- runs the gates over files and reports the `;=>` markers. Done.
4. `lsp` -- serves the language server over stdio; the VS Code client
   launches exactly this. Done (section 8, `tests/lsp.v`).
5. `fmt` -- decided, not blocked: the reader keeps no trivia
   (comments, blank lines), so the formatter is a pretty-printer that
   normalizes everything. Done.
6. `vet` -- the linter hook. Today `vet` and `lint` are one implementation
   behind two names, both running `programs/lint_commit.lip` on a commit
   message. A real vet that walks blip source is the remaining half.
7. `doc` -- generated from `;;` doc comments. Done; the site will want the
   same extractor when pages gain API references.
8. `new` -- scaffolds a `main.blip` plus a test gate. Done.
9. `build` -- the JS backend is done (`blip build` emits a self-contained
   module, `emit-js` prints it). The `.wasm` target waits on the WASM
   phase: V's wasm backend does not support `map` yet, and lacks stdlib
   pieces blip needs (`strconv`, `strings.Builder`, parts of `os`) (§P8).

What does not transfer: flags with no meaning yet. `v` has forty; blip
gets each one when a feature needs it, not when the table looks thin.

## 10. Deferred to the next version: changes that would break programs

These are recorded, not scheduled: each one changes documented behaviour or
accepted output, so it lands behind a version bump with a migration note,
never smuggled into a patch.

1. **Table key order** (`examples/07_config.lip`): the printer sorts keys,
   the example expects insertion order. `blip test` reports 5 mismatches
   today. Fixing it means choosing one order for the printer AND the emitter
   -- every golden transcript with a table moves. Gate when it lands:
   `blip test` green on all examples with no comment edits.
2. **Checking nested `;=>`**: `blip test` documents that only top-level forms
   are checked. Actually checking nested forms would turn today's decorative
   comments (e.g. the stale bare-output notes in `04_errors.lip`) into
   failures overnight. Gate: a nested-vs-top-level fixture proving the rule
   before it changes.
3. **Verbatim `print` plus `println`** (deferred from the working tree to
   protect downstream programs): `print` writes its joined arguments with no
   trailing newline, `println` is the old `print` (same joining, then the
   line ends), `display` goes fully verbatim (bare + no newline, the Scheme
   spelling). Migration for existing programs: replace every line-ending
   `print` with `println`; `blip test` comparisons catch the rest, since
   they compare printed output. Then the Brainfuck "Hello World" becomes one
   line and every transcript fixture moves with it. Gate:
   `tests/embedding.v` (verbatim/line-ending/raw), `tests/emit_js.v` (both
   engines agree), the `programs_run` hello-world check, and re-blessed
   goldens. A complete implementation was built and verified in-tree and
   then reverted to avoid breaking downstream programs.
4. **Syncing against a new V (§7.1)**: written for the pinned-compiler era
   (`V_COMMIT` bumps, source builds). The stock-release workflow
   (`install.sh`/`install.ps1` download the archive) needs its own procedure
   here; until then the section above is history, not instructions. Same for
   the two stale "pinned toolchain" notes in `site/content/getting-started.md`
   and the CI comment about building the pinned compiler from source.
5. ~~**`match*` multi-pattern clauses miss**~~ **done 2026-11-16**: two
   faults, both fixed and gated. (a) `transform_match_star`
   (`vlib/blip/machine/transform.v`) built the `match` pattern from ALL
   clause children instead of from the pattern list's children, so the body
   became an extra pattern and every multi-pattern clause missed
   (`(match* (list 1 2) [(a b) (+ a b)])` answered nil). (b) Both engines
   kept the subject form's `list` head as subject zero (`#<primitive list>`
   rode along), so every arity missed even with (a) fixed; the emitter
   (`vlib/blip/emit/pattern.v`) had the same fault, and both now strip the
   head -- `(list s1 s2 ...)` and the tour's bare grouping `(s1 s2 ...)`
   both build `(list s1 s2 ...)`, a bare variable passes through. Gate met:
   `examples/03_match.lip` carries three `match*` asserts (binding, mixed
   literal/binder, miss-falls-through) that fail without the fix and pass
   with it; `binding_forms`, `emit_js` (29, node-run parity), `examples_run`,
   `programs_run`, `repl_golden`, `contracts`, `lsp`, `hostile`,
   `macros_gate`, and `genprims --check` all green.

