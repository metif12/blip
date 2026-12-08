module main

// The assert-as-documentation gate.
//
// Gleam contributes "assert-as-documentation": an `assert` at the top level
// of a file is an executable promise -- the message string says what the
// line proves, and the machine checks it. `blip test` already evaluates
// every top-level form, but it used to swallow the failure of a form with
// no `;=>` expectation, so a broken promise stayed green. Now a failing
// top-level `assert` fails the gate (file:line plus the message), and a
// passing one counts as a check, `;=>` or not. Asserts nested inside a
// body still run only when that code runs; anything that errors without
// being an `assert` keeps the old silent behavior.
//
// The checks below drive the real binary the way repl_golden.v does, with
// fixtures generated into the temp dir (so no checked-in .blip file can
// drift, and no BOM can sneak in). They need blip.exe beside the repo root:
// build it first with `v -cc gcc -path "vlib|@vlib" -o blip.exe main.v`.

import os

struct Suite {
mut:
	fails int
}

fn (mut s Suite) fail(label string, msg string) {
	s.fails++
	println('FAIL ${label}: ${msg}')
}

fn (mut s Suite) passed(label string, ok bool, detail string, bad string) bool {
	if ok {
		println('ok   ${label} => ${detail}')
	} else {
		s.fail(label, bad)
	}
	return ok
}

// repo_root walks up from this file: tests/assert_doc.v is two levels deep.
fn repo_root() string {
	return os.dir(os.dir(@FILE))
}

$if windows {
	const exe_name = 'blip.exe'
} $else {
	const exe_name = 'blip'
}

// run_test runs `blip test <path>` and answers its exit code and stdout.
fn run_test(exe string, path string) (int, string) {
	r := os.exec([exe, 'test', path])
	return r.exit_code, r.output
}

// run_test_stderr runs `blip test <path>` and answers what it wrote to
// stderr, where the failure lines (file:line plus the message) go.
fn run_test_stderr(exe string, path string) string {
	mut p := os.new_process(exe)
	p.set_args(['test', path])
	p.set_redirect_stdio()
	p.run()
	err := p.stderr_slurp()
	p.wait()
	p.close()
	return err
}

// write_fixture puts one generated .blip fixture into the temp dir and
// answers its path.
fn (mut s Suite) write_fixture(name string, lines []string) string {
	path := os.join_path(os.vtmp_dir(), name)
	os.write_file(path, lines.join('\n')) or {
		s.fail('write ${name}', 'cannot write ${path}')
		return ''
	}
	return path
}

fn main() {
	mut s := Suite{}
	root := repo_root()
	exe := os.join_path(root, exe_name)
	if !os.exists(exe) {
		s.fail('assert doc-tests need the binary', 'no ${exe}; build it first with `v -cc gcc -path "vlib|@vlib" -o ${exe_name} main.v`')
		println('${s.fails} FAILURE(S)')
		exit(1)
		return
	}
	s.passing_asserts_count_and_pass(exe)
	s.failing_assert_fails_the_gate(exe)
	s.failing_assert_with_arrow_still_fails(exe)
	s.non_assert_errors_stay_silent(exe)
	s.uncalled_bodies_do_not_run(exe)

	if s.fails > 0 {
		println('${s.fails} FAILURE(S)')
		exit(1)
		return
	}
	println('assert_doc: all checks passed')
}

// passing_asserts_count_and_pass pins the green half: two passing asserts
// plus one ordinary expectation are three checks, and the gate is green.
fn (mut s Suite) passing_asserts_count_and_pass(exe string) {
	path := s.write_fixture('blip_assert_doc_pass.blip', [
		'(assert (= (+ 1 2) 3) "addition adds")',
		'(assert (string? "hi") "strings are strings")',
		'(+ 1 2) ;=> 3',
		'',
	])
	if path == '' {
		return
	}
	code, out := run_test(exe, path)
	ok := code == 0 && out.contains('3 expectations passed')
	s.passed('passing asserts count and pass', ok, 'three checks, exit 0',
		'exit was ${code}, output: ${out.limit(200)}')
}

// failing_assert_fails_the_gate is the seam itself: a top-level `assert`
// that fails, with no `;=>` anywhere, fails `blip test` and names the
// file, the line, and the promise that broke.
fn (mut s Suite) failing_assert_fails_the_gate(exe string) {
	path := s.write_fixture('blip_assert_doc_fail.blip', [
		'(assert (= 1 2) "one is two")',
		'',
	])
	if path == '' {
		return
	}
	code, out := run_test(exe, path)
	err := run_test_stderr(exe, path)
	ok := code != 0 && out.contains('FAILED') && err.contains('assertion failed')
		msg := err.contains('one is two') && err.contains(':1:')
	s.passed('failing assert fails the gate', ok && msg, 'exit 1 with file:line and the message',
		'exit was ${code}, stdout: ${out.limit(120)}, stderr: ${err.limit(200)}')
}

// failing_assert_with_arrow_still_fails pins the old half of the same rule:
// an assert carrying a `;=>` was always checked, and still is.
fn (mut s Suite) failing_assert_with_arrow_still_fails(exe string) {
	path := s.write_fixture('blip_assert_doc_arrow.blip', [
		'(assert #f "always fails") ;=> nil',
		'',
	])
	if path == '' {
		return
	}
	code, _ := run_test(exe, path)
	s.passed('failing assert with ;=> still fails', code != 0, 'exit ${code}',
		'exit was ${code}, want non-zero')
}

// non_assert_errors_stay_silent pins the seam boundary: only `assert`
// failures fail without a `;=>`. Any other erroring top-level form keeps
// the old behavior, so widening the gate later is a deliberate change.
fn (mut s Suite) non_assert_errors_stay_silent(exe string) {
	path := s.write_fixture('blip_assert_doc_other.blip', [
		'(car 1)',
		'',
	])
	if path == '' {
		return
	}
	code, _ := run_test(exe, path)
	s.passed('non-assert errors stay silent', code == 0, 'exit 0, the old behavior',
		'exit was ${code}, want 0')
}

// uncalled_bodies_do_not_run pins the other boundary: an assert nested in
// a body that never runs is documentation, not a test.
fn (mut s Suite) uncalled_bodies_do_not_run(exe string) {
	path := s.write_fixture('blip_assert_doc_nested.blip', [
		'(def (never-called) (assert #f "unrun"))',
		'(assert (= 1 1) "one is one")',
		'',
	])
	if path == '' {
		return
	}
	code, _ := run_test(exe, path)
	s.passed('uncalled bodies do not run', code == 0, 'exit 0, the nested assert never ran',
		'exit was ${code}, want 0')
}
