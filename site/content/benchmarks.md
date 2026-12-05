# Benchmarks

Numbers worth trusting are measured, not claimed. Every figure below comes from the repo: run the same command on your machine and compare.

## Tail calls: the whole point

A tail call reuses the frame. A million-deep countdown is a loop, not a crash — the continuation count ends at zero.

```
ok   self tail call 250k => 250000   (steps=7000021, kont=0)
ok   mutual tail call 2e4 => pong   (steps=400020,  kont=0)
ok   tail in cond 1e5 => 100000     (steps=2900021, kont=0)
ok   non-tail fib => 6765           (steps=503488,   kont=0)
```

<div class="bench-row"><div class="bench-label"><strong>self tail 250k</strong><span>kont=0</span></div><div class="bench-track"><div class="bench-bar" style="width:100%"></div></div></div>
<div class="bench-row"><div class="bench-label"><strong>mutual 20k</strong><span>kont=0</span></div><div class="bench-track"><div class="bench-bar" style="width:72%"></div></div></div>
<div class="bench-row"><div class="bench-label"><strong>tail in cond 100k</strong><span>kont=0</span></div><div class="bench-track"><div class="bench-bar" style="width:86%"></div></div></div>

Run it yourself:

```
v -cc gcc -path 'vlib|@vlib' -o tail.exe tests/tail_calls.v
./tail.exe
```

## Reader throughput

`src/bench_reader.v` measures lexing plus reading per input shape — identifiers, integers, strings, comments, long strings, quoted forms, and a mixed real corpus. Reports best-of-3 MB/s and forms/s so revisions compare against each other on one machine, not across machines.

```
v -cc gcc -path 'vlib|@vlib' -o bench_reader src/bench_reader.v
./bench_reader
```

The corpus is the real tree: `lib/std.blip`, every example, and both proof programs. Same binary flags, same inputs, best of 3.

## Representation: measured, then chosen

`src/bench_value.v` settled the `Value` layout by exclusion: a boxed sum type cannot hold a recursive pair in V, and a raw union cannot carry a tag plus a payload. The packed tagged struct won by compiling at all — then beat the interface-based alternative on the same workload. The file documents both exclusions with the exact compiler errors, so the decision can be re-checked on every compiler sync.

<div class="callout"><p><strong>How to read these numbers.</strong> Best-of-3 per process, same flags and toolchain pinned in the script, byte-identical reader output as a correctness guard. A number without a machine, a toolchain hash, and a date is a rumor — record all three.</p></div>

## Machine vs node parity

`blip build` emits deterministic bytes — same source twice, identical output. Every example is compared machine-vs-node by `check_example`, and the sandbox is pinned per-machine step limits. Parity is a gate, not an aspiration: both engines agree or the suite fails.

See [status](status.html) for the gates, [embedding](embedding.html) for the sandbox, and the [tour](tour.html) for the language being measured.
