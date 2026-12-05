# blip

A small Lisp dialect in V. Real tail calls, atomic multi-match, flat error pipelines — embedded in V, compiled to JavaScript.

<div class="hero-badge"><span class="dot"></span>v2 · one spelling per idea · errors as values</div>

<div class="hero-actions"><a href="/getting-started.html">Get started</a><a href="/tour.html">Take the tour</a><a href="/playground.html">Try it live</a></div>

<div class="stat-row"><div class="stat"><strong>250k</strong><span>deep tail calls, stack stays at zero</span></div><div class="stat"><strong>match*</strong><span>atomic multi-subject matching</span></div><div class="stat"><strong>Result</strong><span>flat pipelines with use + let assert</span></div><div class="stat"><strong>JS</strong><span>node-parity compiled output</span></div></div>

## A REPL that respects you

```
$ blip
blip:1> (def (fib n)
.......   (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2)))))
blip:1> (fib 20)
6765
blip:1> (count-down 1000000 0)
1000000
```

A million-deep countdown returns instead of crashing. A tail call is a loop iteration, not a stack push.

## Three ideas, one language

<div class="grid-3"><div class="card"><h3>match*, atomically</h3><p>Several values, one clause list. Every pattern must match or the clause is skipped — no nesting.</p></div><div class="card"><h3>use, kept flat</h3><p>Fallible calls chain at one indentation. An error skips the body and becomes the value.</p></div><div class="card"><h3>Opaque types</h3><p>Smart constructors return Results. Invariants hold with no classes and no interfaces.</p></div></div>

```
(match* (list 1 2)
  [(a b) (+ a b)])    ;=> 3
```

Take the [tour](tour.html) for the whole language, or skim [blip in Y minutes](y-min.html) for the five-minute version.

## Errors are values

```
(ok 42)                    ;=> (ok 42)
(err 'not-found)           ;=> (err not-found)

(use (parse-in "key: value")
  (println "parsed:" r1 "=" r2))
```

If the caller should handle it, return a `Result`. If it is impossible, `raise`. Half a design serves neither.

## Embed it, ship it

<div class="grid-2"><div class="card"><h3>V, C, and the web</h3><p>Drive the machine from V with no global state, link clib from C, or serve veb handlers from blip closures.</p></div><div class="card"><h3>Checked before it runs</h3><p>blip check reports arity, type, and exhaustiveness mismatches without evaluating anything.</p></div></div>

```
import blip.embed

mut e := embed.new(h)
v := e.eval('(+ 1 2)')!
println(embed.show(v))            // => 3
```

See [embedding](embedding.html), the [CLI reference](cli.html), and [benchmarks](benchmarks.html).

## Install in a minute

```
curl -fsSL https://metif12.github.io/blip/install.sh | bash
```

Windows (PowerShell):

```
irm https://metif12.github.io/blip/install.ps1 | iex
```

Or [build from source](getting-started.html) with the release V compiler. Every example on this site runs in CI — a sample that does not run does not ship.

<div class="callout"><p><strong>Beyond the REPL.</strong> blip test checks ;=> expectations, blip build emits a self-contained JS module, and blip fmt, vet, doc, lsp, new, and pkg cover the rest of the workflow.</p></div>
