#!/usr/bin/env -S v run

// tools/bench_harness.vsh -- H0 trustworthy bench harness (Track H, item H0).
//
// Why this exists: src/bench_value.v produced three wrong numbers before one
// was corrected, including a 1000x unit error; the probes in src/ are design
// events, not benchmarks. This script makes that error class structurally
// hard. See docs/bench-harness.md for the full method record.
//
// Method (gate H0, all mandatory):
//   * One toolchain, pinned HERE: @VEXE (the compiler running this script,
//     never `v` on PATH) with `-cc gcc -path 'vlib|@vlib'` for every build.
//     `v version`, the flags, the date, and machine info print and are
//     recorded with every result, so a number is never a bare claim.
//   * Best-of-3 inside each process: each workload binary times its own hot
//     loop 3 times and reports the best in explicit nanoseconds.
//   * Median of N alternating A/B/C process runs (default 5 each); the A/B
//     order flips every round (A,B then B,A) to cancel warm-up bias, and C
//     takes the remaining slot (last on even rounds, first on odd rounds).
//   * Correctness guard: reader_probe over examples/*.blip must exit 0 AND
//     produce byte-identical output on the A-side and B-side runs. Any
//     difference fails the run before numbers are reported.
//   * Checksum guard: every process run prints a checksum of the work done;
//     all A/B runs must agree (same n), and every C run must equal the
//     independently recomputed n*(n-1)/2, or the comparison is meaningless.
//   * Units print on every line (ns, with an ms conversion beside it), so a
//     1000x unit error is visible on sight.
//   * Results append to tools/bench_results.jsonl (machine-readable, one JSON
//     object per green run) and tools/bench_results.md (human-readable).
//
// Failure drill: `--inject-probe-mismatch` corrupts the B-side probe bytes
// after capture; the harness must FAIL instead of reporting numbers.
//
// Usage (from the repo root):
//   v -cc gcc run tools/bench_harness.vsh [--rounds N] [--inject-probe-mismatch]

import os
import time

const cc_flag = 'gcc'
const path_flag = 'vlib|@vlib'
const workload_a_src = 'tools/bench_workload_a.v'
const workload_b_src = 'tools/bench_workload_b.v'
const workload_c_src = 'tools/bench_workload_c.v'
const probe_src = 'reader_probe.v'
const results_jsonl = 'tools/bench_results.jsonl'
const results_md = 'tools/bench_results.md'

fn fail(msg string) {
	eprintln('BENCH FAIL: ${msg}')
	exit(1)
}

fn esc(s string) string {
	return s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n').replace('\r', '\\r')
}

fn build(vexe string, out string, src string) {
	r := os.exec([vexe, '-cc', cc_flag, '-path', path_flag, '-o', out, src])
	if r.exit_code != 0 {
		eprintln(r.output)
		fail('build failed for ${src} (exit ${r.exit_code})')
	}
}

fn parse_result(out string, name string) (i64, string, i64) {
	for line in out.split_into_lines() {
		if line.starts_with('BENCH_RESULT name=${name} ') {
			mut best := i64(-1)
			mut check := ''
			mut n := i64(-1)
			for field in line.split(' ') {
				if field.starts_with('best_ns=') {
					best = field.all_after('best_ns=').i64()
				} else if field.starts_with('checksum=') {
					check = field.all_after('checksum=')
				} else if field.starts_with('n=') {
					n = field.all_after('n=').i64()
				}
			}
			if best < 0 || check == '' {
				fail('unparseable BENCH_RESULT line from ${name}: `${line}`')
			}
			return best, check, n
		}
	}
	fail('no BENCH_RESULT line from ${name}; full output:\n${out}')
	return i64(-1), '', i64(-1)
}

fn trial(exe string, name string) (i64, string, i64) {
	r := os.exec([exe])
	if r.exit_code != 0 {
		eprintln(r.output)
		fail('${name} run failed (exit ${r.exit_code})')
	}
	return parse_result(r.output, name)
}

fn median_of(xs []i64) i64 {
	mut c := xs.clone()
	c.sort()
	return c[c.len / 2]
}

fn ms(ns i64) string {
	return '${f64(ns) / 1e6:.3f}'
}

fn main() {
	if !os.is_file('v.mod') || !os.is_file('reader_probe.v') || !os.is_dir('examples') {
		fail('run from the repo root (need v.mod, reader_probe.v, examples/ here)')
	}
	mut rounds := 5
	mut inject := false
	mut k := 0
	for k < os.args.len {
		a := os.args[k]
		if a == '--inject-probe-mismatch' {
			inject = true
		} else if a == '--rounds' && k + 1 < os.args.len {
			rounds = os.args[k + 1].int()
			k++
		}
		k++
	}
	if rounds <= 0 {
		fail('--rounds must be positive, got ${rounds}')
	}

	vexe := @VEXE
	toolchain := os.exec([vexe, 'version']).output.trim_space()
	now := time.now()
	host := os.hostname() or { 'unknown' }
	u := os.uname()
	machine := '${host} / ${u.sysname} ${u.machine}'

	println('bench harness H0 (Track H gate)')
	println('  toolchain : ${toolchain} (via @VEXE, never bare `v` on PATH)')
	println('  flags     : -cc ${cc_flag} -path ${path_flag} (identical for every build)')
	println('  date      : ${now} (unix ${now.unix()})')
	println('  machine   : ${machine}')
	println('  timer     : time.now().unix_nano(); every number carries unit=ns (ms beside it)')
	println('  design    : best-of-3 in-process, median of ${rounds} alternating A/B/C process runs (A/B order flips every round; C takes the remaining slot)')

	tmp := os.join_path(os.temp_dir(), 'blipbench')
	os.rmdir_all(tmp) or {}
	os.mkdir_all(tmp) or { fail('cannot create tmp dir ${tmp}') }
	a_exe := os.join_path(tmp, 'workload_a.exe')
	b_exe := os.join_path(tmp, 'workload_b.exe')
	build(vexe, a_exe, workload_a_src)
	println('  build ok  : ${workload_a_src}')
	build(vexe, b_exe, workload_b_src)
	println('  build ok  : ${workload_b_src}')
	c_exe := os.join_path(tmp, 'workload_c.exe')
	build(vexe, c_exe, workload_c_src)
	println('  build ok  : ${workload_c_src}')

	probe_exe := os.join_path(tmp, 'reader_probe.exe')
	build(vexe, probe_exe, probe_src)
	println('  build ok  : ${probe_src}')
	mut files := []string{}
	for f in os.ls('examples') or { []string{} } {
		if f.ends_with('.blip') {
			files << os.join_path('examples', f)
		}
	}
	files.sort()
	if files.len == 0 {
		fail('no examples/*.blip files found')
	}
	mut cmd := [probe_exe]
	cmd << files
	pa := os.exec(cmd)
	pb := os.exec(cmd)
	mut b_out := pb.output
	if inject {
		b_out += '\nINJECTED-PROBE-MISMATCH\n'
	}
	if pa.exit_code != 0 || pb.exit_code != 0 {
		fail('reader_probe exit nonzero (a=${pa.exit_code} b=${pb.exit_code}):\n${pa.output}\n${b_out}')
	}
	if !pa.output.contains('ALL FILES PARSED') || !b_out.contains('ALL FILES PARSED') {
		fail('reader_probe did not report ALL FILES PARSED on both sides')
	}
	if pa.output != b_out {
		fail('probe guard: A-side (${pa.output.len} bytes) vs B-side (${b_out.len} bytes) reader_probe output differs; refusing to report numbers')
	}
	println('  probe ok  : ${files.len} files, ${pa.output.len} bytes, byte-identical A/B')

	mut a_bests := []i64{}
	mut b_bests := []i64{}
	mut c_bests := []i64{}
	mut c_check := ''
	mut c_n := i64(-1)
	mut check0 := ''
	mut round := 0
	for round < rounds {
		if round % 2 == 0 {
			ba, ca, _ := trial(a_exe, 'a')
			bb, cb, _ := trial(b_exe, 'b')
			bc, cc, cn := trial(c_exe, 'c')
			a_bests << ba
			b_bests << bb
			c_bests << bc
			println('  round ${round + 1}/${rounds} (A,B,C): a=${ba} ns b=${bb} ns c=${bc} ns')
			for c in [ca, cb] {
				if check0 == '' {
					check0 = c
				} else if c != check0 {
					fail('checksum mismatch: ${c} vs ${check0}; A/B did different work')
				}
			}
			if c_check == '' {
				c_check = cc
				c_n = cn
			} else if cc != c_check || cn != c_n {
				fail('C checksum/n mismatch across runs: ${cc}/${cn} vs ${c_check}/${c_n}')
			}
		} else {
			bc, cc, cn := trial(c_exe, 'c')
			bb, cb, _ := trial(b_exe, 'b')
			ba, ca, _ := trial(a_exe, 'a')
			c_bests << bc
			b_bests << bb
			a_bests << ba
			println('  round ${round + 1}/${rounds} (C,B,A): c=${bc} ns b=${bb} ns a=${ba} ns')
			for c in [cb, ca] {
				if check0 == '' {
					check0 = c
				} else if c != check0 {
					fail('checksum mismatch: ${c} vs ${check0}; A/B did different work')
				}
			}
			if c_check == '' {
				c_check = cc
				c_n = cn
			} else if cc != c_check || cn != c_n {
				fail('C checksum/n mismatch across runs: ${cc}/${cn} vs ${c_check}/${c_n}')
			}
		}
		round++
	}
	if check0 == '' {
		fail('no checksums collected')
	}
	if c_check == '' || c_n <= 0 {
		fail('no C checksum collected')
	}
	// C cannot share the A/B cross-check (different n by design: the machine
	// needs fewer iterations for the same wall-clock order). Instead the
	// harness recomputes the closed form independently: a machine that
	// mis-evaluates fails the run instead of passing silently.
	expected_c := c_n * (c_n - 1) / 2
	if c_check != expected_c.str() {
		fail('C checksum wrong: machine answered ${c_check}, expected n*(n-1)/2 = ${expected_c} for n=${c_n}; the machine path is load-bearing')
	}
	total := a_bests.len + b_bests.len
	println('  checksums : all ${total} A/B runs agree (${check0}); all ${c_bests.len} C runs agree (${c_check} = n*(n-1)/2 for n=${c_n})')

	am := median_of(a_bests)
	bm := median_of(b_bests)
	cm := median_of(c_bests)
	ratio := f64(bm) / f64(am)
	c_over_a := f64(cm) / f64(am)
	faster := if bm < am { 'B' } else { 'A' }
	c_faster := if cm < am { 'C' } else { 'A' }
	println('result (median of ${rounds} per side; each entry best-of-3 in-process; unit=ns):')
	println('  A array-sum : median ${am} ns (${ms(am)} ms)  runs ${a_bests}')
	println('  B cons-walk : median ${bm} ns (${ms(bm)} ms)  runs ${b_bests}')
	println('  C machine-sum: median ${cm} ns (${ms(cm)} ms)  runs ${c_bests}')
	println('  B/A         : ${ratio:.3f}x  (${faster} faster)')
	println('  C/A         : ${c_over_a:.3f}x  (${c_faster} faster)')

	entry := '{"date_unix":${now.unix()},"date_human":"${esc(now.str())}","toolchain":"${esc(toolchain)}","machine":"${esc(machine)}","flags":"-cc ${cc_flag} -path ${path_flag}","rounds":${rounds},"timer":"unix_nano","unit":"ns","a_median_ns":${am},"b_median_ns":${bm},"b_over_a":${ratio:.6f},"checksum":"${esc(check0)}","probe_bytes":${pa.output.len},"probe_files":${files.len},"c_median_ns":${cm},"c_over_a":${c_over_a:.6f},"c_checksum":"${esc(c_check)}","c_n":${c_n}}'
	prev_json := os.read_file(results_jsonl) or { '' }
	os.write_file(results_jsonl, prev_json + entry + '\n') or { fail('cannot write ${results_jsonl}') }

	mut md_sec := '## ${now} (unix ${now.unix()})\n\n'
	md_sec += '- toolchain: `${toolchain}`; flags: `-cc ${cc_flag} -path ${path_flag}`; machine: ${machine}\n'
	md_sec += '- A array-sum: median ${am} ns (${ms(am)} ms); runs (ns): ${a_bests}\n'
	md_sec += '- B cons-walk: median ${bm} ns (${ms(bm)} ms); runs (ns): ${b_bests}\n'
	md_sec += '- B/A: ${ratio:.3f}x (${faster} faster). Each run best-of-3 in-process; medians over ${rounds} alternating A/B/C process runs.\n'
	md_sec += '- C machine-sum (REAL CEK via run_str tail-recursive sum): median ${cm} ns (${ms(cm)} ms); runs (ns): ${c_bests}\n'
	md_sec += '- C/A: ${c_over_a:.3f}x (${c_faster} faster). C checksum verified independently as n*(n-1)/2 = ${expected_c} for n=${c_n} (agrees on all ${c_bests.len} C runs).\n'
	md_sec += '- guards: reader_probe over ${files.len} examples/*.blip byte-identical (${pa.output.len} bytes); checksums agree on all runs (${check0}).\n\n'
	prev_md := os.read_file(results_md) or { '# bench results (H0 harness)\n\nAppendix to docs/bench-harness.md: one dated entry per green run. Numbers never stand alone; each entry pins toolchain, flags, date, and machine.\n\n' }
	os.write_file(results_md, prev_md + md_sec) or { fail('cannot write ${results_md}') }

	println('recorded   : ${results_jsonl} + ${results_md}')
	println('BENCH OK')
}
