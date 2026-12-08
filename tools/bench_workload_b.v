module main

// tools/bench_workload_b.v -- demo variant B for the H0 harness: the
// dispatch-heavy side. Computes the SAME checksum as variant A (sum of
// 0..n-1), but the work rides cons cells: one heap pair plus a tag check and
// an as_pair dispatch per element, inside the timed region. B must therefore
// answer slower than A while checksums agree -- the shape H1 dispatch tuning
// would later try to close.

import time
import blip

const n = 300_000

fn main() {
	mut best := i64(9223372036854775807)
	mut checksum := i64(0)
	for _ in 0 .. 3 {
		start := time.now().unix_nano()
		mut lst := blip.nil_value()
		for i in 0 .. n {
			lst = blip.cons(blip.integer(i64(i)), lst)
		}
		mut s := i64(0)
		mut cur := lst
		for cur.tag == .pair {
			p := cur.as_pair() or { panic('bench_workload_b: pair vanished') }
			s += p.car.as_int() or { i64(0) }
			cur = p.cdr
		}
		el := time.now().unix_nano() - start
		checksum = s
		if el < best {
			best = el
		}
	}
	println('BENCH_RESULT name=b best_ns=${best} unit=ns checksum=${checksum} n=${n} iters=3')
}
