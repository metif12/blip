module main

import blip

// Regression probe for the `Value` payload representation.
//
// History: the original design stored payloads behind a `voidptr`. On V 0.5.2
// that silently corrupted programs -- building a 2_000_000-cell cons chain and
// walking it after heap churn reached 25 cells. A `voidptr` declares nothing
// about what it points at, so it is not a typed GC root.
//
// Re-checked 2026-12-08 on V 0.5.3: the voidptr failure no longer reproduces,
// because structs are allocated with scanned memory and Boehm scans heap objects
// conservatively. Value.payload is still a typed `Payload` interface: it is a
// declared root under any collector rather than a voidptr that survives only
// conservative scanning. Scalars carry `none`, so they still cost no allocation.
//
// Run:  v -prod -path 'vlib|@vlib' -o gc_probe.exe src/gc_probe.v && gc_probe.exe

const n = 2_000_000

fn build() blip.Value {
	mut lst := blip.nil_value()
	for i in 0 .. n {
		lst = blip.cons(blip.integer(i64(i)), lst)
	}
	return lst
}

fn walk(root blip.Value) (int, i64) {
	mut s := i64(0)
	mut cur := root
	mut steps := 0
	for cur.tag == .pair {
		pair := cur.as_pair() or { break }
		car := pair.car.as_int() or { break }
		s += car
		cur = pair.cdr
		steps++
	}
	return steps, s
}

fn main() {
	root := build()

	// Churn the heap, then collect, so anything unreachable is really gone.
	mut junk := []string{cap: 200000}
	for i in 0 .. 200000 {
		junk << 'garbage padding to force collection ${i}'
	}
	gc_collect()

	steps, s := walk(root)

	expected_sum := i64(n) * i64(n - 1) / 2
	ok := steps == n && s == expected_sum
	println('walked=${steps}/${n} sum=${s} expected=${expected_sum} -> ${if ok {
		'OK'
	} else {
		'FAIL'
	}}')
	println('junk len=${junk.len} (heap was churned and collected between build and walk)')
	if !ok {
		eprintln('FAIL: payloads are not being kept alive by the GC')
		return
	}
}
