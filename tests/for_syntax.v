module main

/*
 * The for-syntax gate: `(require (for-syntax "macros.blip"))`.
 *
 * The claim is ordering. This machine has no separate expansion pass -- a
 * macro call expands when its form evaluates (step_eval) -- so "loaded at
 * expansion time" can only mean one thing: the file loads BEFORE the
 * requiring file's remaining top-level forms evaluate, wherever the clause
 * sits. A plain require loads in order instead. The gate pins that contrast
 * from both sides:
 *
 *   * use-then-for-syntax-require evaluates: the macro is registered by the
 *     time the use expands, through `load` and through `run_str`.
 *   * use-then-PLAIN-require of the same file fails with an unbound
 *     identifier: without the hoist the use expands first.
 *   * a for-syntax file loads once even when a plain require follows it.
 *   * a missing for-syntax file is a loud error naming for-syntax.
 *
 * Each check returns a bool rather than calling `return` from main: a bare
 * `return` inside an `or` block ends the whole suite (see tests/embedding.v).
 */

import blip
import blip.host
import blip.machine
import blip.printer

struct Suite {
mut:
	fails int
}

fn (mut s Suite) fail(label string, msg string) {
	s.fails++
	println('FAIL ${label}: ${msg}')
}

fn (mut s Suite) ok(label string, detail string) {
	println('ok   ${label} => ${detail}')
}

fn (mut s Suite) record(label string, passed bool, good string, bad string) bool {
	if passed {
		s.ok(label, good)
	} else {
		s.fail(label, bad)
	}
	return passed
}

fn text(v blip.Value) string {
	return printer.write(v)
}

// macro_host serves one macro library: `twice` doubles its argument. The
// quasiquote spelling is the one examples/05_pipelines.blip uses.
fn macro_host() &host.CaptureHost {
	h := host.new_capture()
	h.give_file('fx_macros.blip', '(defmacro twice (x) `(* 2 ,x))\n')
	return h
}

fn (mut s Suite) for_syntax_after_use_expands() bool {
	h := macro_host()
	h.give_file('fx_main.blip', '(def answer (twice 21))\n(require (for-syntax "fx_macros.blip"))\nanswer\n')
	mut m := machine.new_standalone(h)
	got := m.load('fx_main.blip') or {
		s.fail('for-syntax after use expands', 'load: ${err.msg()}')
		return false
	}
	return s.record('for-syntax after use expands', text(got) == '42',
		'use before the clause expanded to 42', 'expected 42, got ${text(got)}')
}

fn (mut s Suite) plain_require_after_use_fails() bool {
	h := macro_host()
	h.give_file('fx_plain.blip', '(def answer (twice 21))\n(require "fx_macros.blip")\nanswer\n')
	mut m := machine.new_standalone(h)
	m.load('fx_plain.blip') or {
		return s.record('plain require after use fails', err.msg().contains('unbound identifier: twice'),
			'use before a plain require is unbound, as documented',
			'wrong error: ${err.msg()}')
	}
	s.fail('plain require after use fails', 'load succeeded without the hoist')
	return false
}

fn (mut s Suite) for_syntax_after_use_expands_via_run_str() bool {
	h := macro_host()
	mut m := machine.new_standalone(h)
	// run_str is the entry `blip run` uses (with source set beside it), so the
	// hoist has to live there too, not only in load.
	m.source = 'fx_main.blip'
	got := m.run_str('(def answer (twice 21))\n(require (for-syntax "fx_macros.blip"))\nanswer\n') or {
		s.fail('for-syntax after use expands via run_str', 'run_str: ${err.msg()}')
		return false
	}
	return s.record('for-syntax after use expands via run_str', text(got) == '42',
		'use before the clause expanded to 42', 'expected 42, got ${text(got)}')
}

fn (mut s Suite) for_syntax_loads_once() bool {
	h := macro_host()
	h.give_file('fx_once.blip', '(require (for-syntax "fx_macros.blip"))\n(def answer (twice 21))\n(require "fx_macros.blip")\nanswer\n')
	mut m := machine.new_standalone(h)
	got := m.load('fx_once.blip') or {
		s.fail('for-syntax loads once', 'load: ${err.msg()}')
		return false
	}
	if text(got) != '42' {
		s.fail('for-syntax loads once', 'expected 42, got ${text(got)}')
		return false
	}
	paths := m.run_str('(module-paths)') or {
		s.fail('for-syntax loads once', 'module-paths: ${err.msg()}')
		return false
	}
	return s.record('for-syntax loads once', text(paths) == '("fx_macros.blip")',
		'one load across the for-syntax and the plain require',
		'expected ("fx_macros.blip"), got ${text(paths)}')
}

fn (mut s Suite) missing_for_syntax_file_errors_loudly() bool {
	h := host.new_capture()
	h.give_file('fx_missing.blip', '(require (for-syntax "fx_nope.blip"))\n1\n')
	mut m := machine.new_standalone(h)
	m.load('fx_missing.blip') or {
		return s.record('missing for-syntax file errors loudly', err.msg().contains('for-syntax'),
			'the error names for-syntax', 'wrong error: ${err.msg()}')
	}
	s.fail('missing for-syntax file errors loudly', 'load succeeded over a missing file')
	return false
}

fn main() {
	mut s := Suite{}
	s.for_syntax_after_use_expands()
	s.plain_require_after_use_fails()
	s.for_syntax_after_use_expands_via_run_str()
	s.for_syntax_loads_once()
	s.missing_for_syntax_file_errors_loudly()

	if s.fails > 0 {
		println('${s.fails} FAILURE(S)')
		exit(1)
		return
	}
	println('for_syntax: all checks passed')
}
