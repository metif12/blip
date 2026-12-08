module main

// tools/bench_workload_a.v -- demo variant A for the H0 harness: the
// dispatch-light baseline. Builds one array of n blip integers once, then the
// timed region sums it with one tag-checked accessor per element. Prints one
// BENCH_RESULT line: best-of-3 in explicit nanoseconds plus a checksum.

import time
import blip

const n = 300_000

fn main() {
	mut vals := []blip.Value{cap: n}
	for i in 0 .. n {
		vals << blip.integer(i64(i))
	}
	mut best := i64(9223372036854775807)
	mut checksum := i64(0)
	for _ in 0 .. 3 {
		start := time.now().unix_nano()
		mut s := i64(0)
		for i in 0 .. vals.len {
			v := vals[i]
			s += v.as_int() or { i64(0) }
		}
		el := time.now().unix_nano() - start
		checksum = s
		if el < best {
			best = el
		}
	}
	println('BENCH_RESULT name=a best_ns=${best} unit=ns checksum=${checksum} n=${n} iters=3')
}
