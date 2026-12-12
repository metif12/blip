module main

// tools/bench_workload_c.v -- workload C for the H0 harness: the
// machine-exercising side. Workloads A (array-sum) and B (cons-walk) are
// pure-V `blip.Value` code that never enters the CEK machine, so a machine
// optimization (e.g. an H1 last-use move) cannot move them by construction.
// C drives the REAL machine: it builds a standalone CEK machine, loads
// lib/std.blip once (setup, outside the timer), then times repeated
// evaluations of a tail-recursive blip sum through `run_str`. Every timed
// nanosecond is spent in the reader + CEK drive loop, so a machine speedup
// or slowdown must show up here. Prints one BENCH_RESULT line: best-of-3 in
// explicit nanoseconds plus a checksum the harness verifies independently
// as n*(n-1)/2 (a wrong machine answer fails the run, it is never silent).

import time
import blip
import blip.host
import blip.machine

const n = 5000

const setup_defs = '(def (c-sum-loop i n acc) (if (< i n) (c-sum-loop (+ i 1) n (+ acc i)) acc)) (def (c-bench-sum n) (c-sum-loop 0 n 0))'

fn run_once(mut m &machine.Machine) i64 {
	v := m.run_str('(c-bench-sum ${n})') or { panic('bench_workload_c: ${err.msg()}') }
	return v.as_int() or { panic('bench_workload_c: non-integer result') }
}

fn main() {
	mut m := machine.new_standalone(host.ConsoleHost{})
	m.load('lib/std.blip') or { panic('bench_workload_c: cannot load std: ${err.msg()}') }
	m.run_str(setup_defs) or { panic('bench_workload_c: setup defs failed: ${err.msg()}') }
	// Warm-up outside the timer: first-run paths, caches.
	_ = run_once(mut m)
	mut best := i64(9223372036854775807)
	mut checksum := i64(0)
	for _ in 0 .. 3 {
		start := time.now().unix_nano()
		checksum = run_once(mut m)
		el := time.now().unix_nano() - start
		if el < best {
			best = el
		}
	}
	println('BENCH_RESULT name=c best_ns=${best} unit=ns checksum=${checksum} n=${n} iters=3')
}
