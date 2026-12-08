# H0 trustworthy bench harness

Track H, item H0 (`docs/011-v2-roadmap.md`). History: `src/bench_value.v`
produced three wrong numbers before one was corrected, including a 1000x
unit error from dividing by 1000 on a timer that already answered in
milliseconds. The probes in `src/` are design events, not benchmarks. The
harness in `tools/bench_harness.vsh` makes that error class structurally
hard instead of relying on care.

## What the gate requires, and where it lives in the script

- **Best-of-3 per process.** Each workload binary (`tools/bench_workload_a.v`,
  `tools/bench_workload_b.v`) times its own hot loop 3 times with
  `time.now().unix_nano()` and prints only the best, as
  `BENCH_RESULT name=<a|b> best_ns=<N> unit=ns checksum=<S> ...`.
- **Median of alternating A/B runs.** The harness runs `--rounds N` (default
  5) per side, flipping the order every round (A,B then B,A) to cancel
  warm-up bias, and reports the median of the per-process bests plus the
  B/A ratio.
- **Same flags, toolchain pinned in the script.** Every build goes through
  `@VEXE` (the compiler running the script, never `v` on PATH) with
  `-cc gcc -path 'vlib|@vlib'`. `v version`, the flags, the date (human +
  unix), and machine info (hostname + `os.uname()`) print at the top of
  every run and are stored with the numbers.
- **Byte-identical `reader_probe` correctness guard.** `reader_probe.v` is
  built with the same flags and run over `examples/*.blip` twice (once
  labelled A-side, once B-side). Both runs must exit 0, both must report
  `ALL FILES PARSED`, and their stdout must be byte-identical, or the
  harness exits 1 before reporting any number.
- **Checksum guard.** All process runs (A and B) must print the same
  checksum, proving both sides did the same work. A mismatch fails the run.
- **Explicit units.** Every timing line carries `unit=ns` with an ms
  conversion beside it, so a 1000x error is visible on sight.
- **Recorded, never bare.** Each green run appends one JSON object to
  `tools/bench_results.jsonl` (machine-readable) and one dated section to
  `tools/bench_results.md` (human-readable). Both entries carry toolchain,
  flags, date, machine, medians, ratio, checksum, and probe byte count.

## Usage (from the repo root)

```sh
v -cc gcc run tools/bench_harness.vsh [--rounds N] [--inject-probe-mismatch]
```

`--inject-probe-mismatch` corrupts the B-side probe bytes after capture.
The harness must print `BENCH FAIL` and exit 1 instead of reporting
numbers. That is the failure drill; it touches no repo files.

## The demonstration A/B

H1/H2 are out of scope for H0: no interpreter code is tuned here. The two
workloads exercise the harness end to end on a dispatch-relevant shape:

- **A (`bench_workload_a.v`):** one array of 300,000 blip integers, summed
  with one tag-checked accessor per element.
- **B (`bench_workload_b.v`):** the same checksum (sum of 0..299,999) via
  cons cells — one heap pair plus tag check plus `as_pair` dispatch per
  element, built and walked inside the timed region.

B must measure slower than A while checksums agree. If a future H1 fast
path narrows that gap, this is the comparison that shows it.

## Adding a workload

1. Copy `tools/bench_workload_a.v`, keep the `BENCH_RESULT` line shape
   (`name=`, `best_ns=` in nanoseconds from `unix_nano()`, `checksum=` of
   the work done, `unit=ns`), best-of-3 in-process.
2. Point the harness at it (extend the A/B pair or add a flag). Do not
   change the guard, pin, or record logic to accommodate a workload — a
   workload that cannot satisfy the guards is the finding, not the script.
