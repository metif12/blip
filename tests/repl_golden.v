module main

/*
 * The REPL gate.
 *
 * Two halves, and the second is the one that matters:
 *
 *   * In-process checks driven through a CaptureHost. Fast, precise, and able to
 *     assert on individual behaviours: that a definition survives from one line to
 *     the next, that an unfinished form is INCOMPLETE rather than broken, that a
 *     bad form does not end the session.
 *   * One golden test that pipes a script into the real binary's stdin and diffs
 *     stdout against a checked-in fixture. This is the only thing that can see the
 *     prompt, the banner, the order of the writes, and anything the Host
 *     indirection got wrong.
 *
 * The fixture is tests/golden/repl.txt. It is checked in rather than regenerated
 * in place, because a golden test that writes its own expectation tests nothing.
 * When the output changes on purpose, read the new output and confirm every line
 * of it before updating the fixture -- the whole value here is that the diff is
 * small enough to read.
 */

import os
import blip
import blip.host
import blip.repl

struct Suite {
mut:
	fails int
}

fn (mut s Suite) fail(label string, msg string) {
	s.fails++
	println('FAIL ${label}: ${msg}')
}

// passed is the reporting helper: it prints ok only when the check holds, and
// returns whether to carry on reporting.
fn (mut s Suite) passed(label string, ok bool, detail string, bad string) bool {
	if ok {
		println('ok   ${label} => ${detail}')
	} else {
		s.fail(label, bad)
	}
	return ok
}

// repo_root walks up from this file: tests/repl_golden.v is two levels deep.
fn repo_root() string {
	return os.dir(os.dir(@FILE))
}

$if windows {
	const exe_name = 'blip.exe'
} $else {
	const exe_name = 'blip'
}

fn prompt_for(buffer string) string {
	return repl.prompt(buffer)
}

fn main() {
	mut s := Suite{}
	s.definitions_persist_between_lines()
	s.an_unfinished_form_is_not_an_error()
	s.an_unfinished_string_is_not_an_error()
	s.a_bad_form_does_not_end_the_session()
	s.a_read_error_does_not_end_the_session()
	s.load_and_reload_use_the_running_machine()
	s.a_missing_load_reports_and_continues()
	s.quit_stops_reading()
	s.the_prompt_shows_the_depth()
	s.golden_stdin_to_stdout()
	s.nested_expectations_are_documentation_by_default()
	s.nested_flag_checks_nested_prints()
	s.doc_golden_matches()
	s.doc_std_matches_api_page()

	if s.fails > 0 {
		println('${s.fails} FAILURE(S)')
		exit(1)
		return
	}
	println('repl: all checks passed')
}

// ---- in-process checks -------------------------------------------------

fn (mut s Suite) definitions_persist_between_lines() bool {
	lines := ['(def x 41)', '(def (f) (+ x 1))', '(f)']
	h := host.new_capture()
	mut r := repl.new(h)
	r.run_lines(lines)
	want := ['x', 'f', '42']
	return s.passed('definitions persist between lines', h.lines() == want,
		'three lines, one machine', 'got ${h.lines()}, want ${want}')
}

fn (mut s Suite) an_unfinished_form_is_not_an_error() bool {
	lines := ['(def (sq x)', '  (* x x))', '(sq 7)']
	h := host.new_capture()
	mut r := repl.new(h)
	r.run_lines(lines)
	want := ['sq', '49']
	return s.passed('an unfinished form is not an error', h.lines() == want,
		'two lines for one form, then the answer', 'got ${h.lines()}, want ${want}')
}

fn (mut s Suite) an_unfinished_string_is_not_an_error() bool {
	lines := ['(display "one', ' two")']
	h := host.new_capture()
	mut r := repl.new(h)
	r.run_lines(lines)
	// The newline the two lines were joined with is INSIDE the string literal --
	// the reader accepts a literal newline there -- so the captured transcript
	// contains one. `display` is verbatim (roadmap A1.2), so nothing lands in
	// lines; what matters is that nothing errored and both halves arrived.
	got := h.transcript()
	ok := got.contains('one') && got.contains(' two') && !got.contains('error')
	return s.passed('an unfinished string is not an error', ok,
		'a string spanning two lines was read whole', 'got ${h.lines()} / ${got}')
}

fn (mut s Suite) a_bad_form_does_not_end_the_session() bool {
	h := host.new_capture()
	mut r := repl.new(h)
	r.run_lines(['(car 1)', '(def fine 1)', 'fine'])
	got := h.lines().join('|')
	want := 'error: car: car expects a pair, got 1|fine|1'
	return s.passed('a bad form does not end the session', got == want,
		'one error, then two more forms evaluated', 'got ${got}, want ${want}')
}

fn (mut s Suite) a_read_error_does_not_end_the_session() bool {
	h := host.new_capture()
	mut r := repl.new(h)
	// A stray closing bracket is a real syntax error, not an unfinished form. The
	// session must report it rather than sit waiting for a bracket that is never
	// coming -- which is why is_open() uses a depth scan and not the reader's
	// `incomplete` diagnostic.
	r.run_lines([')', '(def fine 2)', 'fine'])
	got := h.lines().join('|')
	ok := got.ends_with('|fine|2')
	return s.passed('a read error does not end the session', ok,
		'a stray bracket was reported and the session carried on', 'got ${got}')
}

fn (mut s Suite) load_and_reload_use_the_running_machine() bool {
	h := host.new_capture()
	mut r := repl.new(h)
	h.give_file('lib.blip', '(def from-file 10)\n(def (twice n) (* 2 n))')
	r.run_lines(['(def before 1)', ',l lib.blip', '(twice from-file)', 'before', ',r'])
	got := h.lines().join('|')
	want := 'before|loaded lib.blip|20|1|loaded lib.blip'
	return s.passed('load and reload use the running machine', got == want,
		'a definition from before the load survives it, and ,r works', 'got ${got}, want ${want}')
}

fn (mut s Suite) a_missing_load_reports_and_continues() bool {
	h := host.new_capture()
	mut r := repl.new(h)
	r.run_lines([',l nope.blip', '(+ 1 1)'])
	got := h.lines().join('|')
	want := 'error: no such file in the capture host: nope.blip|2'
	return s.passed('a missing load reports and continues', got == want,
		'the error did not end the session', 'got ${got}, want ${want}')
}

fn (mut s Suite) quit_stops_reading() bool {
	h := host.new_capture()
	mut r := repl.new(h)
	r.run_lines(['(+ 1 2)', ',q', '(car 1)'])
	return s.passed('quit stops reading', h.lines() == ['3'], 'nothing after ,q was evaluated',
		'got ${h.lines()}')
}

fn (mut s Suite) the_prompt_shows_the_depth() bool {
	cases := [
		['(+ 1 2)', 'blip:1> '],
		['(def (f x)', 'blip:2> '],
		['(+ 1', 'blip:2> '],
		['(print "a string', 'blip:2> '],
		['"a string', 'blip"> '],
		['(print "a string")', 'blip:1> '],
		['; a comment with ( in it', 'blip:1> '],
		['#| a block ( comment |#', 'blip:1> '],
	]
	mut bad := ''
	for c in cases {
		got := prompt_for(c[0])
		if got != c[1] {
			bad += 'for "${c[0]}" got "${got}" want "${c[1]}"; '
		}
	}
	return s.passed('the prompt shows the depth', bad == '',
		'depth, strings and comments all read right', bad)
}

// ---- the golden half ----------------------------------------------------

fn (mut s Suite) golden_stdin_to_stdout() bool {
	root := repo_root()
	exe := os.join_path(root, exe_name)
	if !os.exists(exe) {
		s.fail('golden stdin to stdout', 'no ${exe}; build it first with `v -cc gcc -path "vlib|@vlib" -o ${exe_name} main.v`')
		return false
	}
	tmp := os.vtmp_dir()
	script := os.join_path(tmp, 'blip_repl_in.txt')
	got := os.join_path(tmp, 'blip_repl_out.txt')
	want_path := os.join_path(os.dir(@FILE), 'golden${os.path_separator}repl.txt')

	// The input is written here rather than checked in, because it is also the
	// documentation of what the session does: multi-line input, a failure, a
	// recovery, a failed load, and a quit. `,l no-such-file.blip` is here to prove
	// that a FAILED load does not end the session either.
	input := [
		'(def (greet name)',
		'  (format "hello, ~a" name))',
		'(greet "world")',
		'(car 1)',
		'(greet "again")',
		',l no-such-file.blip',
		'(greet "still here")',
		'(println "a string',
		'that spans two lines")',
		'(format "~s" "quoted here")',
		',q',
		'(print "never reached")',
		'',
	]
	// stdin comes from the script file, exactly like `< script` redirection,
	// but through os.Process pipes: os.exec has no stdin parameter, and the
	// point of this half is that the REAL binary reads REAL stdin.
	script_text := input.join('\n')
	os.write_file(script, script_text) or {
		s.fail('golden stdin to stdout', 'cannot write ${script}')
		return false
	}
	if os.exists(got) {
		os.rm(got) or {}
	}
	mut p := os.new_process(exe)
	p.set_args([]string{})
	p.set_stdin_path(script)
	p.set_redirect_stdio()
	p.run()
	out := p.stdout_slurp()
	p.wait()
	p.close()
	os.write_file(got, out) or {
		s.fail('golden stdin to stdout', 'cannot write ${got}')
		return false
	}
	mut actual := os.read_file(got) or {
		s.fail('golden stdin to stdout', 'cannot read ${got}; the binary produced nothing')
		return false
	}
	mut expected := os.read_file(want_path) or {
		s.fail('golden stdin to stdout', 'missing fixture ${want_path}')
		return false
	}
	// The fixture was written on Windows and has CRLF; the REPL writes LF. The
	// comparison is about what the session printed, not which line ending the
	// platform happened to use, so both are normalised to LF first.
	actual = actual.replace('\r\n', '\n')
	expected = expected.replace('\r\n', '\n')
	if actual == expected {
		println('ok   golden stdin to stdout => ${actual.trim_space().split('\n').len} lines match')
		return true
	}
	s.fail('golden stdin to stdout', first_difference(expected, actual))
	return false
}

// nested_expectations_are_documentation_by_default pins the A1.3 rule: a
// nested `;=>` -- even a wrong one -- never fails `blip test`. The fixture
// carries a deliberately false nested expectation and still exits 0.
fn (mut s Suite) nested_expectations_are_documentation_by_default() bool {
	root := repo_root()
	exe := os.join_path(root, exe_name)
	fix := os.join_path(root, 'tests', 'nested_ignored.blip')
	code := os.exec([exe, 'test', fix]).exit_code
	return s.passed('nested expectations are documentation by default', code == 0,
		'a wrong nested ;=> still exits 0', 'exit was ${code}')
}

// nested_flag_checks_nested_prints pins the opt-in half: `--nested` fails
// the same fixture (the nested print mismatches per-fragment), passes a
// fixture whose nested prints are true, and names the rule in the output.
fn (mut s Suite) nested_flag_checks_nested_prints() bool {
	root := repo_root()
	exe := os.join_path(root, exe_name)
	tmp := os.vtmp_dir()
	ignored := os.join_path(root, 'tests', 'nested_ignored.blip')
	checked := os.join_path(root, 'tests', 'nested_checked.blip')
	out := os.join_path(tmp, 'blip_nested_flag.out')
	bad := os.exec([exe, 'test', '--nested', ignored]).exit_code
	good_run := os.exec([exe, 'test', '--nested', checked])
	os.write_file(out, good_run.output) or {}
	good := good_run.exit_code
	msg := os.read_file(out) or { '' }
	ok := bad != 0 && good == 0
	return s.passed('nested flag checks nested prints', ok,
		'--nested fails the wrong nesting and passes the true one',
		'bad exit ${bad}, good exit ${good}, output: ${msg.limit(200)}')
}

// doc_golden_matches pins the `blip doc` format byte for byte: the demo
// fixture covers every shape doc understands (def with annotated params,
// plain value, undocumented def, defmacro, struct, ignored trailing doc),
// and the golden is the exact stdout.
fn (mut s Suite) doc_golden_matches() bool {
	root := repo_root()
	exe := os.join_path(root, exe_name)
	fix := os.join_path(root, 'tests', 'doc_demo.blip')
	got_path := os.join_path(os.vtmp_dir(), 'blip_doc_demo.out')
	want_path := os.join_path(root, 'tests', 'golden', 'doc_demo.md')
	got := os.exec([exe, 'doc', fix]).output
	os.write_file(got_path, got) or {}
	want := os.read_file(want_path) or { '' }
	// CRLF would be a platform artifact, not a doc change: the CLI writes
	// LF, and so does the golden.
	ok := got.replace('\r\n', '\n') == want.replace('\r\n', '\n')
	return s.passed('blip doc matches the golden', ok, 'fixture format pinned',
		'got ${got.len} bytes, want ${want.len} bytes')
}

// doc_std_matches_api_page is the freshness gate for the site API
// reference: site/content/api.md is `blip doc lib/std.blip` under a fixed
// header, so editing the std without regenerating the page fails here.
// The header is the first three lines (title, blank, generated-by note).
fn (mut s Suite) doc_std_matches_api_page() bool {
	root := repo_root()
	exe := os.join_path(root, exe_name)
	got_path := os.join_path(os.vtmp_dir(), 'blip_doc_std.out')
	got := os.exec([exe, 'doc', os.join_path(root, 'lib', 'std.blip')]).output
	os.write_file(got_path, got) or {}
	page := os.read_file(os.join_path(root, 'site', 'content', 'api.md')) or { '' }
	lines := page.split_into_lines()
	if lines.len < 4 {
		return s.passed('api.md carries the std reference', false, 'page too short', page.len.str())
	}
	header_ok := lines[0] == '# Blip API reference'
		&& lines[2] == 'Generated by `blip doc lib/std.blip`; do not edit.'
	mut body := lines[4..].join('\n')
	if page.ends_with('\n') {
		body += '\n'
	}
	ok := header_ok && body.replace('\r\n', '\n') == got.replace('\r\n', '\n')
	return s.passed('api.md carries the std reference', ok, 'freshness pinned',
		'header ${header_ok}, body ${body.len} vs ${got.len} bytes')
}

// first_difference prints a small window around the first line that differs,
// because "expected N lines, got M" does not tell anyone what changed.
fn first_difference(expected string, actual string) string {
	mut elines := expected.trim_space().split('\n')
	mut alines := actual.trim_space().split('\n')
	mut i := 0
	for i < elines.len && i < alines.len {
		if elines[i] != alines[i] {
			return 'line ${i + 1}:\n  want: ${elines[i]}\n  got:  ${alines[i]}'
		}
		i++
	}
	if i < elines.len {
		return 'the fixture has ${elines.len - i} more line(s) after line ${i}; got ends at "${if i < alines.len {
			alines[i]
		} else {
			''
		}}"\nfull output:\n${actual}'
	}
	return 'the output has ${alines.len - i} more line(s) than the fixture after line ${i}\nfull output:\n${actual}'
}
