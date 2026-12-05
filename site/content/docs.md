# Docs

Everything worth reading, on one page. Start with the five-minute versions, go deep with the references.

<div class="doc-index"><a href="/getting-started.html"><strong>Getting started</strong><span>Install, first run, scaffold a project.</span></a><a href="/y-min.html"><strong>Blip in Y minutes</strong><span>The whole language, fast and narrow.</span></a><a href="/tour.html"><strong>Tour</strong><span>The full language walk, every snippet runnable.</span></a><a href="/cli.html"><strong>CLI reference</strong><span>Every blip command on one page.</span></a><a href="/api.html"><strong>API reference</strong><span>Every stdlib function, generated from source.</span></a><a href="/embedding.html"><strong>Embedding</strong><span>Drive blip from V and C, serve the web.</span></a><a href="/benchmarks.html"><strong>Benchmarks</strong><span>Measured numbers and how to reproduce them.</span></a><a href="/status.html"><strong>Status</strong><span>What is done, what is next, and the gates.</span></a></div>

## Design

- [Language design](docs/design.html) — motivation, the machine, the trade-offs.
- [One spelling per idea](docs/spellings.html) — the canonical table (v1 rule; v2 removes the aliases).
- [Macros at emit time](docs/macros.html) — how the JS backend expands macros.
- [Macro auto-expansion](docs/macro-expansion.html) — bare calls expand at evaluation time.

## Guides

- [Embedding from V](docs/v-embedding.html) — the `blip/embed` facade in full.
- [C API](docs/c-api.html) — the stable C ABI, ownership, sandboxing.

## Internals

- [veb bridge](docs/veb-bridge.html) — how a blip closure becomes a request handler.
- [WASM backend](docs/wasm.html) — the `.wasm` target and what blocks it.

## History

- [v2 roadmap](docs/v2-roadmap.html) — the record of what v2 contains, track by track.
- [v1 roadmap](docs/v1-roadmap.html) — archive; intent at the time, not achievement.
