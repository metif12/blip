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
//   * Median of N alternating A/B process runs (default 5 each); the run
//     order flips every round (A,B then B,A) to cancel warm-up bias.
//   * Correctness guard: reader_probe over examples/*.blip must exit 0 AND
//     produce byte-identical output on the A-side and B-side runs. Any
//     difference fails the run before numbers are reported.
//   * Checksum guard: every process run prints a checksum of the work done;
//     all runs (A and B) must agree, or the comparison is meaningless.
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

fn parse_result(out string, name string) (i64, string) {
	for line in out.split_into_lines() {
		if line.starts_with('BENCH_RESULT name=${name} ') {
			mut best := i64(-1)
			mut check := ''
			for field in line.split(' ') {
				if field.starts_with('best_ns=') {
					best = field.all_after('best_ns=').i64()
				} else if field.starts_with('checksum=') {
					check = field.all_after('checksum=')
				}
			}
			if best < 0 || check == '' {
				fail('unparseable BENCH_RESULT line from ${name}: `${line}`')
			}
			return best, check
		}
	}
	fail('no BENCH_RESULT line from ${name}; full output:\n${out}')
	return i64(-1), ''
}

fn trial(exe string, name string) (i64, string) {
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
	println('  design    : best-of-3 in-process, median of ${rounds} alternating A/B process runs')

	tmp := os.join_path(os.temp_dir(), 'blipbench')
	os.rmdir_all(tmp) or {}
	os.mkdir_all(tmp) or { fail('cannot create tmp dir ${tmp}') }
	a_exe := os.join_path(tmp, 'workload_a.exe')
	b_exe := os.join_path(tmp, 'workload_b.exe')
	build(vexe, a_exe, workload_a_src)
	println('  build ok  : ${workload_a_src}')
	build(vexe, b_exe, workload_b_src)
	println('  build ok  : ${workload_b_src}')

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
	mut check0 := ''
	mut round := 0
	for round < rounds {
		if round % 2 == 0 {
			ba, ca := trial(a_exe, 'a')
			bb, cb := trial(b_exe, 'b')
			a_bests << ba
			b_bests << bb
			println('  round ${round + 1}/${rounds} (A,B): a=${ba} ns b=${bb} ns')
			for c in [ca, cb] {
				if check0 == '' {
					check0 = c
				} else if c != check0 {
					fail('checksum mismatch: ${c} vs ${check0}; A/B did different work')
				}
			}
		} else {
			bb, cb := trial(b_exe, 'b')
			ba, ca := trial(a_exe, 'a')
			b_bests << bb
			a_bests << ba
			println('  round ${round + 1}/${rounds} (B,A): b=${bb} ns a=${ba} ns')
			for c in [cb, ca] {
				if check0 == '' {
					check0 = c
				} else if c != check0 {
					fail('checksum mismatch: ${c} vs ${check0}; A/B did different work')
				}
			}
		}
		round++
	}
	if check0 == '' {
		fail('no checksums collected')
	}
	total := a_bests.len + b_bests.len
	println('  checksums : all ${total} runs agree (${check0})')

	am := median_of(a_bests)
	bm := median_of(b_bests)
	ratio := f64(bm) / f64(am)
	faster := if bm < am { 'B' } else { 'A' }
	println('result (median of ${rounds} per side; each entry best-of-3 in-process; unit=ns):')
	println('  A array-sum : median ${am} ns (${ms(am)} ms)  runs ${a_bests}')
	println('  B cons-walk : median ${bm} ns (${ms(bm)} ms)  runs ${b_bests}')
	println('  B/A         : ${ratio:.3f}x  (${faster} faster)')

	entry := '{"date_unix":${now.unix()},"date_human":"${esc(now.str())}","toolchain":"${esc(toolchain)}","machine":"${esc(machine)}","flags":"-cc ${cc_flag} -path ${path_flag}","rounds":${rounds},"timer":"unix_nano","unit":"ns","a_median_ns":${am},"b_median_ns":${bm},"b_over_a":${ratio:.6f},"checksum":"${esc(check0)}","probe_bytes":${pa.output.len},"probe_files":${files.len}}'
	prev_json := os.read_file(results_jsonl) or { '' }
	os.write_file(results_jsonl, prev_json + entry + '\n') or { fail('cannot write ${results_jsonl}') }

	mut md_sec := '## ${now} (unix ${now.unix()})\n\n'
	md_sec += '- toolchain: `${toolchain}`; flags: `-cc ${cc_flag} -path ${path_flag}`; machine: ${machine}\n'
	md_sec += '- A array-sum: median ${am} ns (${ms(am)} ms); runs (ns): ${a_bests}\n'
	md_sec += '- B cons-walk: median ${bm} ns (${ms(bm)} ms); runs (ns): ${b_bests}\n'
	md_sec += '- B/A: ${ratio:.3f}x (${faster} faster). Each run best-of-3 in-process; medians over ${rounds} alternating A/B process runs.\n'
	md_sec += '- guards: reader_probe over ${files.len} examples/*.blip byte-identical (${pa.output.len} bytes); checksums agree on all runs (${check0}).\n\n'
	prev_md := os.read_file(results_md) or { '# bench results (H0 harness)\n\nAppendix to docs/bench-harness.md: one dated entry per green run. Numbers never stand alone; each entry pins toolchain, flags, date, and machine.\n\n' }
	os.write_file(results_md, prev_md + md_sec) or { fail('cannot write ${results_md}') }

	println('recorded   : ${results_jsonl} + ${results_md}')
	println('BENCH OK')
}
