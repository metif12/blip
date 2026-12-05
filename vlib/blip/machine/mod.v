module machine

// M3: the CEK machine.
//
// State is (control, environment, continuation). Control is either "evaluate
// this form" or "a value came back". The continuation is an explicit array of
// tagged frames, which buys three things:
//
//   * TAIL CALLS ARE FREE. Applying a closure does not push a frame: the body is
//     evaluated with whatever continuations remain. So a tail call -- including
//     MUTUAL recursion -- is a loop iteration rather than a stack mutation.
//     Steel needs a separate TCOJMP opcode for this and still ships
//     SELFTAILCALLNOARITY.
//   * The stack is a plain heap array, so fibers later need no representation
//     change at all: capture the array and resume it.
//   * No bytecode serializer, so there is nothing to version and no encoder to
//     get wrong.
//
// Derived forms (`let`, `when`, `cond`, `loop`, ...) are implemented as
// TRANSFORMATIONS to the core forms, not as extra continuation types. That
// keeps the core small -- quote, if, def, set!, fn, begin, and
// application -- and means every derived form inherits tail-call behaviour for
// free rather than needing it re-implemented per form.
//
// Kont is one tagged struct rather than a sum type, because V 0.5.2 cannot
// initialise a sum-type variant field from a local. See vlib/blip/mod.v.

$if !wasm32 {
	import os
}
import strconv
import blip
import blip.host
import blip.manifest
import blip.prims
import blip.printer
import blip.reader

@[flag]
enum Ctl {
	eval_form
	return_value
}

// Machine is @[heap] so that a `&Machine` is known to point at the heap. Without
// it V refuses every mutation through a machine reference held in another struct
// -- "cannot be assigned outside unsafe blocks as it might refer to an object
// stored on stack" -- which is most of what a REPL or a host does, since both hold
// the machine rather than own it inline.
@[heap]
pub struct Machine {
pub mut:
	arena   &reader.Arena
	kstack  []blip.Kont
	globals blip.EnvId
	envs    blip.EnvArena
	prims   map[string]blip.PrimFn
	// ctx_prims are machine-aware extensions registered by the embedder. A pure
	// PrimFn sees only its args; a CtxPrimFn also sees the machine, so it can
	// read the host, the current env, or limits. Checked before prims.
	ctx_prims map[string]CtxPrimFn
	ctl       Ctl = .eval_form
	form      blip.NodeId
	env       blip.EnvId
	val       blip.Value
	// val2 holds the value a `try` is going to return while its #:finally runs.
	// One slot, not a stack: `#:finally` runs once and its own body does not
	// touch val2.
	val2      blip.Value
	steps     int
	max_steps int = 100_000_000
	max_kont  int = 4_000_000
	out       []string
	gensym    int
	host      host.Host
	// veb handlers registered by a blip program: path -> closure.
	veb_handlers map[string]blip.Value
	// source_name labels where the code being evaluated came from. It appears in
	// every error message, and a REPL that reports "unbound identifier: x" with
	// no indication of which of forty definitions introduced x is unusable.
	// `require` also resolves relative paths against it.
	source string
	// src_text is the source code being evaluated, kept so an error can show the
	// surrounding lines. Set by run_str and load before evaluation begins.
	src_text string
	// loaded is the set of module paths this machine has already evaluated.
	loaded []string
	// applied_manifest is the blip.mod last handed to apply_manifest, kept
	// so E2b `blip check` can name the manifest line that disabled a
	// capability. Empty until the embedder or CLI applies one.
	applied_manifest manifest.Manifest
	// check_strict is the `#:strict` mode of the exhaustiveness question:
	// `blip check --strict` (and only it) turns the not-exhaustive warning
	// into an error. A mode flag on the machine, set by the caller like
	// `applied_manifest`, so the twenty-odd check_form recursions do not
	// each carry one more parameter.
	check_strict bool
	// macros names the procedures defmacro created, so macex can tell a macro from
	// a function without guessing from its shape.
	macros []string
	// expanding_macros is the stack of macro names currently being expanded
	// (A3). A name already on the stack means the macro expands to itself
	// (directly or indirectly); fail fast instead of spinning.
	expanding_macros []string
	// swallow_errors controls whether call_value turns a drive error into nil.
	// Defaults to true (existing embedder-friendly behaviour); macro expansion
	// sets it false so a failing macro reports instead of silently nil-ing.
	swallow_errors bool = true
	// How a failed run reports itself: `step_err` carries the message, and a
	// finished run leaves its value in `drv_val`.
	step_err string
	drv_val  blip.Value
	// Single-entry env lookup cache: tight loops re-read the same name in the
	// same frame, and each lookup walks parent pointers with a map probe per
	// frame. The entry is valid only when cache_ok and the arena version
	// matches; def/set bump the version, so a stale hit is impossible.
	cache_env  blip.EnvId = blip.no_env
	cache_name string
	cache_val  blip.Value
	cache_gen  u64
	cache_ok   bool
	// ---- fibers (roadmap B4) -------------------------------------------
	//
	// A fiber is saved CEK control state: the continuation stack plus the
	// registers around it. The stack is a plain heap array, so suspending
	// is a struct copy and resuming is the reverse -- no representation
	// work, which is why fibers are cheap here and threads are not.
	fibers map[int]Fiber
	// fiber_seq hands out fiber ids. Ids are never reused: a stale id
	// fails loudly (`no such fiber`) instead of addressing a stranger.
	fiber_seq int
	// current_fiber is the fiber whose control state is loaded, or -1 for
	// the top level. `yield` outside a fiber is a passthrough.
	current_fiber int = -1
	// suspended/suspend_val/suspend_why is the yield protocol: `yield`
	// inside a fiber records its value and reason, and the drive loop
	// exits at the top of its next iteration with drv_val set.
	suspended   bool
	suspend_val blip.Value
	suspend_why string
	// fiber_deadline is an absolute step count for a budgeted resume, or
	// -1 for none. Checked only between V-stack boundaries (see vdepth):
	// a budget that fired mid-callback would abandon the callback's
	// V frame, so it waits for open code instead.
	fiber_deadline int = -1
	// vdepth counts V-stack machine re-entries (call_value, macro
	// expansion, generated evaluation). Yielding across one would
	// abandon its V frame on resume, so `yield` refuses loudly there
	// instead of corrupting -- straight-line code and plain function
	// calls (goto, no V frame) suspend fine.
	vdepth int
}

// Fiber is one suspended computation: the thunk that started it plus the
// control state saved at its last suspension, or its answer.
struct Fiber {
pub mut:
	thunk  blip.Value
	kstack []blip.Kont
	ctl    Ctl
	form   blip.NodeId
	env    blip.EnvId
	val    blip.Value
	val2   blip.Value
	// status: ready | suspended | paused | done | failed.
	status string
	result blip.Value
	errmsg string
}

// new_machine builds a machine over an arena the caller already owns. The suites
// use it because they read their own source.
// stability: stable
pub fn new_machine(a &reader.Arena) &Machine {
	return new_machine_with(a, &host.ConsoleHost{})
}

// new_machine_with is new_machine plus a host. Everything else about the machine
// is the same; only where print goes and where `load` reads from differ.
// stability: stable
pub fn new_machine_with(a &reader.Arena, h host.Host) &Machine {
	// The reference fields (arena, globals, env, host) must be initialised inside
	// an unsafe block.
	mut m := unsafe {
		&Machine{
			arena:        a
			kstack:       []blip.Kont{}
			envs:         blip.EnvArena{}
			globals:      blip.no_env
			env:          blip.no_env
			prims:        prims.table()
			ctx_prims:    map[string]CtxPrimFn{}
			host:         h
			veb_handlers: map[string]blip.Value{}
		}
	}
	// The global environment must be a real frame, not `no_env`: `no_env` is the
	// null env, and a `def` into it dereferences nil. Getting this wrong
	// crashes on the first `(def ...)` with no diagnostic.
	m.globals = m.envs.new_env(blip.no_env)
	m.env = m.globals
	return m
}

// new_standalone builds a machine that owns its arena, so an embedder does not
// have to keep one alive or know that it has to.
//
// The arena is a heap reference rather than a field the caller passes in, because
// a second source read APPENDS to it: every NodeId already stored in a closure or
// a continuation frame has to stay valid, so there can only ever be one.
// stability: stable
pub fn new_standalone(h host.Host) &Machine {
	a := &reader.Arena{
		nodes:    []reader.Datum{}
		children: []reader.NodeId{}
	}
	return new_machine_with(a, h)
}

// ---------------------------------------------------------------- the loop

// reset returns the control state to "nothing in flight".
//
// Without it, an ABORTED program leaves its continuation frames on the stack, and
// the next evaluation returns into them instead of finishing. The symptom is not
// an error: it is a wrong value, produced by a stale frame from a program that
// already failed. tests/embedding.v provokes it on purpose.
//
// `quasi_to_value` saves and restores the same fields by hand, because it calls
// eval_one from the MIDDLE of an evaluation and must not clear what it is in.
fn (mut m Machine) reset() {
	m.kstack = []blip.Kont{}
	m.ctl = .eval_form
	m.env = m.globals
	m.form = blip.no_node
	m.val = blip.nil_value()
	// A fresh evaluation is never a resumed suspension: without this, a
	// stale flag would exit the drive loop before stepping.
	m.suspended = false
	m.suspend_val = blip.nil_value()
	m.suspend_why = ''
}

// run evaluates top-level forms in order and returns the last value.
// stability: stable
pub fn (mut m Machine) run(forms []blip.NodeId) !blip.Value {
	mut last := blip.nil_value()
	// An index loop, not `for f in forms`: the element type is a type alias from
	// another module, and V 0.5.2 emits the unresolved name into the generated C
	// for a range loop over such a slice. See docs/010-roadmap.md 7.3.
	mut i := 0
	for i < forms.len {
		m.reset()
		m.form = forms[i]
		m.ctl = .eval_form
		last = m.drive()!
		i++
	}
	return last
}

// run_str parses and evaluates `src` in THIS machine and returns the last value.
//
// One call, so an embedder never holds an Arena or a form list. The nodes are
// appended to the machine's own arena rather than read into a fresh one: a
// closure defined by the first run_str holds a NodeId, and a second arena would
// renumber it.
// stability: stable
pub fn (mut m Machine) run_str(src string) !blip.Value {
	m.src_text = src
	res := m.arena.read_source(src, m.where())
	return m.run_checked(res)
}

// run_forms evaluates forms already read into this machine's arena. It reports
// read diagnostics as an error rather than printing them, because a caller that
// embeds a machine has no one to print to.
// stability: internal
pub fn (mut m Machine) run_checked(res reader.Forms) !blip.Value {
	if res.diags.len > 0 {
		d := res.diags[0]
		if m.src_text != '' {
			return error(blip.format_error(m.where(), m.src_text, d.line, d.col, d.msg, 1))
		}
		return error('${m.where()}:${d.line}:${d.col}: ${d.msg}${if res.diags.len > 1 {
			' (and ${res.diags.len - 1} more)'
		} else {
			''
		}}')
	}
	return m.run(res.forms)
}

// load reads `path` through the host and evaluates it in this machine, so
// definitions made in the file are visible to the caller afterwards.
//
// It deliberately does not create a machine of its own. A `load` that started a
// fresh machine would run the file perfectly and then throw away every definition
// in it, which is the specific failure the roadmap calls out.
//
// v2 loads `.blip` files only (roadmap A2). A `.lip` or `.vl` path is
// refused with a migration line instead of a warning: rename to `.blip`
// and run `blip migrate` on the file.
// stability: stable
pub fn (mut m Machine) load(path string) !blip.Value {
	if path.ends_with('.lip') || path.ends_with('.vl') {
		return error('blip: ${path}: v2 loads .blip files only; rename to .blip and run `blip migrate` on it')
	}
	src := m.host.host_load(path)!
	prev := m.source
	prev_text := m.src_text
	defer {
		m.source = prev
		m.src_text = prev_text
	}
	m.source = path
	m.src_text = src
	res := m.arena.read_source(src, m.where())
	return m.run_checked(res)
}

// resolve_module maps a package name to the file that implements it.
//
// `owner/repo` is looked up directly, because that is what `blip pkg install`
// records and it is unambiguous. A bare `repo` is searched across owners, which
// is a convenience with exactly one failure mode: two owners publishing the same
// repo name, where the one found is whichever os.ls happens to return first.
// That ambiguity is why the direct form is the one worth using.
$if wasm32 {
	fn (m &Machine) resolve_module(name string) ?string {
		return none
	}
} $else {
	fn (m &Machine) resolve_module(name string) ?string {
		if name == '' {
			return none
		}
		base := 'blip_modules'
		direct := os.join_path(os.join_path(base, name), 'blip.blip')
		if os.exists(direct) {
			return direct
		}
		if name.contains('/') {
			return none
		}
		entries := os.ls(base) or { return none }
		for owner in entries {
			if owner.starts_with('.') {
				continue
			}
			candidate := os.join_path(os.join_path(base, owner), name)
			if !os.is_dir(candidate) {
				continue
			}
			entry := os.join_path(candidate, 'blip.blip')
			if os.exists(entry) {
				return entry
			}
		}
		return none
	}
}

// eval_import loads an installed package into the RUNNING machine.
//
// The same machine, not a fresh one: definitions cannot cross into a second
// machine, so importing into a separate one would leave every name in the
// package unbound at the call site.
// stability: stable
pub fn (mut m Machine) eval_one(f blip.NodeId) !blip.Value {
	m.reset()
	m.form = f
	m.ctl = .eval_form
	return m.drive()
}

// eval_string parses and evaluates `src` as a sequence of top-level forms,
// evaluating each in turn and returning the last value. Unlike run_str it does
// not stop at the first failure: the REPL needs to keep going, and so does a
// file that prints a warning and carries on.
// stability: internal
pub fn (mut m Machine) eval_string_lenient(src string) !blip.Value {
	res := m.arena.read_source(src, m.where())
	mut last := blip.nil_value()
	mut i := 0
	for i < res.forms.len {
		last = m.eval_one(res.forms[i])!
		i++
	}
	return last
}

// Generated definitions refer to the user's struct declaration, never byte
// offsets in the temporary source string used to implement that declaration.
fn (mut m Machine) eval_generated(src string) !blip.Value {
	origin := m.form_origin()
	form := m.form
	start := m.arena.nodes.len
	res := m.arena.read_source(src, origin.file)
	for i in start .. m.arena.nodes.len {
		m.arena.nodes[i].origin = origin
		m.arena.nodes[i].line = origin.line
		m.arena.nodes[i].col = origin.col
	}
	defer { m.form = form }
	// A V-stack boundary: `yield` across it would abandon this frame on
	// resume, and a budget must wait for open code for the same reason.
	m.vdepth++
	defer { m.vdepth-- }
	return m.run_checked(res)
}

fn (mut m Machine) drive() !blip.Value {
	finished := m.drive_steps()
	if !finished {
		return error(m.step_err)
	}
	return m.drv_val
}

// drive_steps is drive's loop. It returns false for "no value: look at
// `step_err`", and true for "the answer is in `drv_val`".
//
// Every error below this loop is a returned value, never a panic: accessors
// answer `!T`, prims check arity before indexing, and out-of-range indices
// are bounds-checked where the index comes from user data. There is no
// safety net here anymore -- and none is needed, because nothing below can
// throw. A V panic above this boundary (the reader, the emitter, the suites
// that call step functions directly) still dies loudly the way it always
// did, which is correct: those are machinery bugs, not user input.
//
// (The 0.5.2 release has no recover(), so the old defer/recover net could not
// come along. The discipline above is what replaced it: total functions, with
// the proof obligation carried by the type rather than caught at runtime.)
fn (mut m Machine) drive_steps() bool {
	m.step_err = ''
	for {
		// A fiber suspension exits here, before stepping: `yield`
		// records the value and the loop hands it back as the answer.
		// `resume` reads the flag to tell suspension from completion.
		if m.suspended {
			m.drv_val = m.suspend_val
			return true
		}
		m.steps++
		if m.steps > m.max_steps {
			m.step_err = 'step limit exceeded: the program did not terminate'
			return false
		}
		// A budgeted resume pauses between V-stack boundaries (see
		// vdepth): firing mid-callback would abandon the callback's
		// frame, so the deadline waits for open code.
		if m.current_fiber >= 0 && m.fiber_deadline >= 0 && m.vdepth == 0
			&& m.steps >= m.fiber_deadline {
			m.suspend_val = blip.nil_value()
			m.suspend_why = 'paused'
			m.suspended = true
			m.drv_val = blip.nil_value()
			return true
		}
		if m.kstack.len > m.max_kont {
			m.step_err = 'continuation too deep: non-tail recursion is too deep'
			return false
		}
		// Two control states, so this is an if rather than a match. V 0.5.2
		// demands an `else` arm on a match over an enum even when every value is
		// covered, and there is no honest third state to put there.
		if m.ctl == .eval_form {
			m.step_eval() or {
				// step_eval errors were decorated in the old drive, and stay
				// decorated here; step_return errors propagate raw, as they
				// always did. The REPL prefixes both with `error: `, so a
				// second decoration would read as `error: error: ...`.
				m.step_err = m.decorate_error(err.msg())
				return false
			}
		} else {
			done := m.step_return() or {
				m.step_err = err.msg()
				return false
			}
			if !done {
				m.drv_val = m.val
				return true
			}
		}
	}
	// Unreachable: the loop above returns on every path that leaves the
	// machine (a value, an error, or a limit). It stays because the checker
	// requires a trailing return for a bool function.
	return false
}

// kont builds a continuation frame. The env field inside Kont is a reference
// field, so V requires the literal to be unsafe.
fn (mut m Machine) kont(tag blip.KontTag) blip.Kont {
	return unsafe {
		blip.Kont{
			tag: tag
		}
	}
}

fn (mut m Machine) push(k blip.Kont) {
	m.kstack << k
}

fn (mut m Machine) pop() blip.Kont {
	last := m.kstack[m.kstack.len - 1]
	m.kstack = m.kstack[..m.kstack.len - 1]
	return last
}

fn (m &Machine) form_origin() blip.SourceLocation {
	if m.form < 0 || int(m.form) >= m.arena.nodes.len {
		return blip.SourceLocation{}
	}
	return m.arena.node(m.form).origin
}

fn (mut m Machine) locate_node(id blip.NodeId) blip.NodeId {
	m.arena.nodes[int(id)].origin = m.form_origin()
	return id
}

fn (mut m Machine) ret() {
	// Fast path: a value that already carries an origin keeps it
	// (with_tree_origin returns it unchanged), so skip the arena lookup and
	// the call entirely. Fresh values take the same path as before.
	if m.val.origin.line == 0 {
		m.val = m.val.with_tree_origin(m.form_origin())
	}
	m.ctl = .return_value
}

fn (mut m Machine) goto(form blip.NodeId) {
	m.form = form
	m.ctl = .eval_form
}

// Every failure in the machine is spelled `return error(msg)`.
//
// A helper such as `fn (m &Machine) err(msg string) !` is tempting and does not
// work: V 0.5.2 cannot infer a generic type parameter from the enclosing
// function's return type, so a generic `err[T]` has to be written `err[bool](..)`
// at every site -- more typing than `error(...)` and easier to get wrong. The
// built-in `error` is already generic and already inferred, so it wins.

// ------------------------------------------------------------------- EVAL

fn (mut m Machine) step_eval() ! {
	id := m.form
	d := m.arena.node(id)

	match d.tag {
		.nil {
			m.val = blip.nil_value()
			m.ret()
			return
		}
		.bool {
			m.val = blip.boolean(d.i != 0)
			m.ret()
			return
		}
		.int {
			m.val = blip.integer(d.i)
			m.ret()
			return
		}
		.char {
			m.val = blip.rune(u32(d.i))
			m.ret()
			return
		}
		.float {
			m.val = blip.float(d.f)
			m.ret()
			return
		}
		.str {
			m.val = blip.string(d.value)
			m.ret()
			return
		}
		.kw {
			m.val = blip.keyword(d.value)
			m.ret()
			return
		}
		.sym {
			return m.eval_symbol(d.value)
		}
		.quoted {
			m.val = m.datum_to_value(m.arena.kids_view(id)[0])!
			m.ret()
			return
		}
		.quasi {
			m.val = m.quasi_to_value(m.arena.kids_view(id)[0])!
			m.ret()
			return
		}
		.list {
			// Fast path: most forms are applications, which need only kids[0].
			// A copying kids() per application allocates a short-lived slice
			// on every call (10k tail calls = 10k slices for GC). Peek with a
			// zero-copy view first; only special/field forms pay for the copy.
			// Safe: no arena append happens between the view and its last use.
			view := m.arena.kids_view(id)
			if view.len == 0 {
				// `()` is the empty list, not nil: a form has to produce the
				// value it reads as, and the examples assert `(list) ;=> ()`.
				m.val = blip.empty_list()
				m.ret()
				return
			}
			head := m.arena.node(view[0])
			// A3: a bare call to a macro expands at evaluation time, instead of
			// evaluating its arguments and applying the macro body as a function.
			if head.tag == .sym && head.value in m.macros {
				if head.value in m.expanding_macros {
					return error('macro expands to itself: ${head.value}')
				}
				m.expanding_macros << head.value
				prev_swallow := m.swallow_errors
				m.swallow_errors = false
				expanded := m.macex(id) or {
					m.swallow_errors = prev_swallow
					// pop expanding stack
					m.expanding_macros = m.expanding_macros[..m.expanding_macros.len - 1]
					return err
				}
				m.swallow_errors = prev_swallow
				m.expanding_macros = m.expanding_macros[..m.expanding_macros.len - 1]
				txt := printer.write(expanded)
				f := m.arena.read_forms(txt)
				if f.diags.len > 0 {
					return error('macro expansion did not re-parse: ${f.diags[0].msg}')
				}
				if f.forms.len != 1 {
					return error('macro expansion yielded ${f.forms.len} forms')
				}
				m.form = f.forms[0]
				m.steps++
				return
			}
			mut is_app := true
			if head.tag == .sym {
				if special_form(head.value) || head.value.contains('.') {
					is_app = false
				}
			}
			if is_app {
				mut nf := m.kont(.app_fn)
				nf.rest = id
				nf.env = m.env
				m.push(nf)
				m.goto(view[0])
				return
			}
			kids := m.arena.kids(id)
			return m.eval_list(id, kids)
		}
		.table, .vector, .array {
			return m.eval_collection(id)
		}
		else {
			// Everything self-evaluating that has no arm above -- rationals,
			// characters, bytes. A match with no `else` compiles here and then
			// spins at run time: nothing sets `m.val`, so the machine re-enters
			// the same form until the step limit fires. That is what `(print 1/3)`
			// did: a step limit error instead of a number.
			m.val = m.datum_to_value(id)!
			m.ret()
			return
		}
	}
}

fn (mut m Machine) eval_symbol(name string) ! {
	// nil and the boolean symbols evaluate to themselves
	match name {
		'nil', 'none' {
			m.val = blip.nil_value()
			m.ret()
			return
		}
		'true' {
			m.val = blip.boolean(true)
			m.ret()
			return
		}
		'false' {
			m.val = blip.boolean(false)
			m.ret()
			return
		}
		else {}
	}

	if m.cache_ok && m.env == m.cache_env && name == m.cache_name && m.cache_gen == m.envs.version {
		m.val = m.cache_val
		m.ret()
		return
	}
	if found := m.envs.lookup(m.env, name) {
		m.val = found
		m.cache_env = m.env
		m.cache_name = name
		m.cache_val = found
		m.cache_gen = m.envs.version
		m.cache_ok = true
		m.ret()
		return
	}
	// `p.x` is one symbol to the reader, so `(p.x)` -- a call with no arguments --
	// has to mean "read the field". A plain lookup would report "unbound identifier:
	// p.x", which is exactly the sort of message that sends a reader looking for a
	// missing definition that is really a struct field.
	if name.contains('.') {
		return m.eval_field_access(name)
	}
	if name in m.prims || name in m.ctx_prims || machine_builtin(name) {
		m.val = blip.new_prim(name)
		m.ret()
		return
	}
	return error('unbound identifier: ${name}')
}

// machine_builtin is the list of names call_primitive handles itself rather than
// through the prims table, because each one needs the machine: `apply` re-enters
// it, `error` and `raise` abort, `format` and `gensym` read machine state, the
// sequence functions call a user's closure, and `print`/`println`/`display`
// write to the host.
//
// They have to be listed in eval_symbol as well as handled here. They were not,
// and `(error "boom")` therefore failed as "unbound identifier: error" before it
// ever reached the application: the name did not resolve, so the abort path was
// dead code for exactly the input it exists to handle.
fn machine_builtin(name string) bool {
	// Match is O(1) dispatch and allocates nothing, unlike `name in [...]`,
	// which built a fresh array on every call. This runs on every symbol lookup.
	match name {
		'apply', 'error', 'raise', 'format', 'gensym', 'print', 'println', 'display', 'echo', 'veb-route',
		'yield', 'spawn', 'resume', 'fiber-status', 'fiber-done?', 'module-paths', 'read-line', 'map', 'filter', 'reject', 'keep', 'fold', 'reduce', 'for-each',
		'vector-map', 'any?', 'every?', 'sort-by', 'ok', 'err', 'ok?', 'err?', 'ok-value',
		'err-value', 'map-result', 'unwrap-or', 'try-result', 'lazy-unwrap', 'lazy-map-result',
		'flatten-result', 'all-results' {
			return true
		}
		else {
			return false
		}
	}
}

// show_value renders one argument. `quoted` distinguishes `print`/`println`
// from `display`: the first two show strings with their quotes and `display`
// shows them bare. The newline policy lives one level up: `println` ends the
// line, `print` and `display` are verbatim.
fn show_value(a blip.Value, quoted bool) string {
	if a.tag == .string && !quoted {
		return a.as_string() or { panic('unreachable: show_value matched .string') }
	}
	return printer.write(a)
}

// ------------------------------------------------- higher-order sequences

// hof is map/filter/reject/keep/for-each/vector-map. They differ only in what they
// keep and what they return, so one loop with a mode keeps them consistent --
// `keep` and `filter` are the same predicate with opposite answers, and having
// them as separate functions is how they drift.
//
// The sequence filter is called `reject`, not `remove`. `remove` is the TABLE
// operation and it is older: `(remove {:a 1} :a)` means "a table without :a". Two
// meanings under one name would have had to be chosen at the call site, and the
// examples use both.
fn (mut m Machine) hof(name string, args []blip.Value) ! {
	if args.len < 2 {
		return error('${name} expects at least 2 arguments, got ${args.len}')
	}
	f := args[0]
	src := args[1]
	items := prims.seq(src) or { return error('${name}: ${err.msg()}') }
	// The container comes from the INPUT, not the name. `vector-map` is a name
	// that says "map, and give me a vector", and it used to be the only way to
	// get one: `(map f [1 2 3])` answered `(1 4 9)`, a list, so the caller had
	// to know to spell the function differently to keep the type they passed in.
	// Reading `src.tag` costs nothing and makes map over a vector give a vector.
	want_vector := src.tag == .vector || src.tag == .array || name == 'vector-map'
	keep := name in ['filter', 'keep']
	drop := name == 'reject'
	mut out := []blip.Value{}
	mut one := []blip.Value{cap: 1}
	mut i := 0
	for i < items.len {
		one = one[..0]
		one << items[i]
		v := m.call_value(f, one)!
		if drop {
			if !v.truthy() {
				out << items[i]
			}
		} else if keep {
			if v.truthy() {
				out << items[i]
			}
		} else {
			out << v
		}
		i++
	}
	if name == 'for-each' {
		m.val = blip.nil_value()
		m.ret()
		return
	}
	if want_vector {
		m.val = blip.vector(out)
		m.ret()
		return
	}
	m.val = blip.list_from(out)
	m.ret()
}

// fold is left-associative with an explicit initial value; reduce takes the first
// element as the initial one, which is the only difference between them that
// matters and is a whole extra function in every Lisp that has both.
fn (mut m Machine) fold(name string, args []blip.Value) ! {
	if name == 'reduce' && args.len == 2 {
		items := prims.seq(args[1]) or { return error('reduce: ${err.msg()}') }
		if items.len == 0 {
			return error('reduce: the sequence is empty, so there is nothing to start from')
		}
		mut call := []blip.Value{}
		call << args[0]
		mut i := 1
		for i < items.len {
			call << items[i]
			i++
		}
		m.val = m.call_value(args[0], call)!
		m.ret()
		return
	}
	if args.len < 3 {
		return error('${name} expects at least 3 arguments, got ${args.len}')
	}
	mut acc := args[1]
	items := prims.seq(args[2]) or { return error('${name}: ${err.msg()}') }
	mut call := []blip.Value{cap: 2}
	mut i := 0
	for i < items.len {
		call = call[..0]
		call << acc
		call << items[i]
		acc = m.call_value(args[0], call)!
		i++
	}
	m.val = acc
	m.ret()
}

fn (mut m Machine) any_every(name string, args []blip.Value) ! {
	if args.len < 2 {
		return error('${name} expects 2 arguments, got ${args.len}')
	}
	items := prims.seq(args[1]) or { return error('${name}: ${err.msg()}') }
	mut one := []blip.Value{cap: 1}
	mut i := 0
	for i < items.len {
		one = one[..0]
		one << items[i]
		v := m.call_value(args[0], one)!
		if name == 'any?' && v.truthy() {
			m.val = v
			m.ret()
			return
		}
		if name == 'every?' && !v.truthy() {
			m.val = v
			m.ret()
			return
		}
		i++
	}
	// `any?` over an empty sequence is false and `every?` is true: the universal
	// quantifier over nothing holds. The other way round makes `(every? p '())`
	// false and every filter-then-check pipeline wrong at the edges.
	m.val = blip.boolean(name == 'every?')
	m.ret()
}

fn (mut m Machine) sort_by(args []blip.Value) ! {
	if args.len != 2 {
		return error('sort-by expects 2 arguments, got ${args.len}')
	}
	items := prims.seq(args[1]) or { return error('sort-by: ${err.msg()}') }
	mut keys := []blip.Value{}
	mut one := []blip.Value{cap: 1}
	mut i := 0
	for i < items.len {
		one = one[..0]
		one << items[i]
		keys << m.call_value(args[0], one)!
		i++
	}
	m.val = prims.sort_by_keyed(items, keys)!
	m.ret()
}

// call_value applies a callable value with no re-entry into the machine loop.
//
// It pushes a sentinel-free `.done` continuation instead of using call_closure,
// because call_closure GOTOS the body -- which is right for a normal call and
// wrong here: the caller is in the middle of call_primitive and would be
// overwritten. So this saves the control state, applies, drives to completion,
// and puts the state back. That is why eval_one had to save and restore too.
// stability: internal
pub fn (mut m Machine) call_value(f blip.Value, args []blip.Value) !blip.Value {
	saved_k := m.kstack
	saved_ctl := m.ctl
	saved_form := m.form
	saved_env := m.env
	saved_val := m.val
	m.kstack = []blip.Kont{}
	m.ctl = .eval_form
	m.env = m.globals
	m.vdepth++
	m.apply_values(f, args) or {
		m.vdepth--
		return err
	}
	out := m.drive() or {
		// A nested failure inside a fiber belongs to the fiber: swallowing
		// it here (the embedder's convenience outside fibers) would hide
		// the loud yield-across-boundary refusal as a silent nil and let
		// the fiber run on corrupted. Propagate; `resume` marks it failed.
		if m.current_fiber >= 0 {
			m.vdepth--
			return err
		}
		if !m.swallow_errors {
			m.vdepth--
			return err
		}
		blip.nil_value()
	}
	m.vdepth--
	m.kstack = saved_k
	m.ctl = saved_ctl
	m.form = saved_form
	m.env = saved_env
	m.val = saved_val
	return out
}

// fiber_resume runs a fiber until it yields, pauses on its budget, finishes,
// or fails. The protocol is save/swap/drive/harvest: the outer control
// state is parked in locals, the fiber's is loaded, a nested drive runs it,
// and afterwards the fiber's state is written back and the outer restored.
// A nested drive is sound here because suspension can only happen with a
// clean V stack: `yield` refuses across V-stack boundaries (see vdepth),
// and the budget waits for open code the same way.
fn (mut m Machine) fiber_resume(name string, args []blip.Value) ! {
	if args.len < 1 || args.len > 2 {
		return error('resume expects a fiber id and an optional step budget, got ${args.len} argument(s)')
	}
	id := args[0].as_int() or {
		return error('resume expects a fiber id, got ${printer.write(args[0])}')
	}
	mut fb := m.fibers[int(id)] or { return error('no such fiber: ${id}') }
	if fb.status == 'done' {
		return error('fiber ${id} is done')
	}
	if fb.status == 'failed' {
		return error('fiber ${id} failed: ${fb.errmsg}')
	}
	if int(id) == m.current_fiber {
		return error('a fiber cannot resume itself')
	}
	budget := if args.len == 2 {
		args[1].as_int() or {
			return error('resume expects a step budget, got ${printer.write(args[1])}')
		}
	} else {
		i64(-1)
	}
	if budget < -1 {
		return error('resume budget must be non-negative, got ${budget}')
	}
	// Park the outer control state. The fiber owns the machine until the
	// nested drive returns; the cache goes with the env, so it is dropped.
	saved_k := m.kstack
	saved_ctl := m.ctl
	saved_form := m.form
	saved_env := m.env
	saved_val := m.val
	saved_val2 := m.val2
	saved_cur := m.current_fiber
	saved_deadline := m.fiber_deadline
	m.cache_ok = false
	if fb.status == 'ready' {
		m.kstack = []blip.Kont{}
		m.ctl = .eval_form
		m.env = m.globals
		m.form = blip.no_node
		m.val = blip.nil_value()
		m.val2 = blip.nil_value()
		m.apply_values(fb.thunk, []blip.Value{}) or {
			fb.status = 'failed'
			fb.errmsg = err.msg()
			m.fibers[int(id)] = fb
			m.kstack = saved_k
			m.ctl = saved_ctl
			m.form = saved_form
			m.env = saved_env
			m.val = saved_val
			m.val2 = saved_val2
			m.current_fiber = saved_cur
			m.fiber_deadline = saved_deadline
			m.cache_ok = false
			return error('fiber ${id} failed to start: ${err.msg()}')
		}
	} else {
		m.kstack = fb.kstack
		m.ctl = fb.ctl
		m.form = fb.form
		m.env = fb.env
		m.val = fb.val
		m.val2 = fb.val2
	}
	m.current_fiber = int(id)
	m.suspended = false
	m.suspend_val = blip.nil_value()
	m.suspend_why = ''
	m.fiber_deadline = if budget >= 0 { m.steps + int(budget) } else { -1 }
	res := m.drive() or {
		msg := err.msg()
		mut gone := m.fibers[int(id)] or { Fiber{status: 'failed'} }
		gone.status = 'failed'
		gone.errmsg = msg
		m.fibers[int(id)] = gone
		m.kstack = saved_k
		m.ctl = saved_ctl
		m.form = saved_form
		m.env = saved_env
		m.val = saved_val
		m.val2 = saved_val2
		m.current_fiber = saved_cur
		m.fiber_deadline = saved_deadline
		m.suspended = false
		m.cache_ok = false
		return error('fiber ${id} failed: ${msg}')
	}
	if m.suspended {
		// Yield or budget pause: harvest the loaded control state back
		// into the fiber, then park it and hand the value to the outer.
		mut held := m.fibers[int(id)] or { Fiber{} }
		held.kstack = m.kstack
		held.ctl = m.ctl
		held.form = m.form
		held.env = m.env
		held.val = m.val
		held.val2 = m.val2
		held.status = if m.suspend_why == 'paused' { 'paused' } else { 'suspended' }
		held.result = m.suspend_val
		m.fibers[int(id)] = held
		m.kstack = saved_k
		m.ctl = saved_ctl
		m.form = saved_form
		m.env = saved_env
		m.val = m.suspend_val
		m.val2 = saved_val2
		m.current_fiber = saved_cur
		m.fiber_deadline = saved_deadline
		m.suspended = false
		m.cache_ok = false
		m.ret()
		return
	}
	mut fin := m.fibers[int(id)] or { Fiber{} }
	fin.status = 'done'
	fin.result = res
	m.fibers[int(id)] = fin
	m.kstack = saved_k
	m.ctl = saved_ctl
	m.form = saved_form
	m.env = saved_env
	m.val = res
	m.val2 = saved_val2
	m.current_fiber = saved_cur
	m.fiber_deadline = saved_deadline
	m.cache_ok = false
	m.ret()
	return
}

// -------------------------------------------------------------- Result

// A Result is a plain list whose head is the symbol `ok` or `err`, so it prints
// as `(ok 42)`, compares structurally, and needs no new Value tag. The obvious
// alternative -- a dedicated struct -- makes every result a special case in the
// printer, in `=`, and in the pattern matcher, for no gain.
fn is_result_of(v blip.Value, kind string) bool {
	if v.tag != .pair {
		return false
	}
	head := (v.as_pair() or { panic('unreachable: is_result_of matched .pair') }).car
	if head.tag != .symbol {
		return false
	}
	return (head.as_string() or { panic('unreachable: is_result_of checked .symbol') }) == kind
}

fn kind_of(v blip.Value) string {
	if v.tag == .pair {
		head := (v.as_pair() or { panic('unreachable: kind_of matched .pair') }).car
		if head.tag == .symbol {
			return head.as_string() or { panic('unreachable: kind_of checked .symbol') }
		}
	}
	return 'not-a-result'
}

fn inner_value(v blip.Value) !blip.Value {
	if v.tag != .pair {
		return blip.nil_value()
	}
	cdr := (v.as_pair() or { return error(err.msg()) }).cdr
	if cdr.tag != .pair {
		return blip.nil_value()
	}
	return (cdr.as_pair() or { return error(err.msg()) }).car
}

// result_combinator is map-result, try-result, lazy-map-result and lazy-unwrap.
// The lazy ones are separate names rather than a flag, because in a Lisp every
// argument is evaluated eagerly, so `(lazy-map-result (err 'e) (fn [x] (/ x 0)))`
// has already run `(/ x 0)` by the time the function is called. The name is the
// only place the laziness can be stated.
fn (mut m Machine) result_combinator(name string, args []blip.Value) ! {
	if args.len != 2 {
		return error('${name} expects 2 arguments, got ${args.len}')
	}
	lazy_unwrap := name == 'lazy-unwrap'
	if is_result_of(args[0], 'ok') {
		if lazy_unwrap {
			rest := prims.seq(args[0])!
			if rest.len > 1 {
				m.val = rest[1]
			} else {
				m.val = blip.nil_value()
			}
			m.ret()
			return
		}
	} else if lazy_unwrap {
		// lazy-unwrap on an (err _) RUNS the thunk, which is the whole reason it
		// takes a function: `unwrap-or` has its default evaluated on every call,
		// this one only pays for it when there is no value to unwrap.
		m.val = m.call_value(args[1], []blip.Value{})!
		m.ret()
		return
	} else {
		// map-result, try-result and lazy-map-result all pass an (err _)
		// straight through. They used to return args[1] instead -- the FUNCTION
		// itself -- which printed as `#<closure`. There was nothing to curry:
		// the application had already evaluated the second argument, so the
		// only thing left to do with the error was hand it back.
		m.val = args[0]
		m.ret()
		return
	}
	mut one := []blip.Value{}
	one << inner_value(args[0])!
	v := m.call_value(args[1], one)!
	if is_result_of(v, 'err') {
		m.val = v
		m.ret()
		return
	}
	m.val = blip.list_from([blip.symbol('ok'), v])
	m.ret()
}

fn (mut m Machine) eval_list(id blip.NodeId, kids []blip.NodeId) ! {
	head := m.arena.node(kids[0])
	if head.tag == .sym {
		if special_form(head.value) {
			return m.eval_special(head.value, id, kids)
		}
		// A dotted head is a FIELD, not a call. `(p.x)` reads the field; `(p.y := 99)`
		// updates it. The reader cannot tell a field read from a one-argument call,
		// so the shape does: the marker `:=` in the second slot means update, and
		// anything else is a read.
		//
		// Without the read branch, `(p.x)` as a statement fell through to the
		// application path, the field value was evaluated and then applied, and the
		// error was "cannot apply 1: not a function" -- with no line number, which
		// is why it looked like it came from a `:=` several lines later.
		if head.value.contains('.') {
			if kids.len == 3 && m.is_update_marker(kids[1]) {
				return m.eval_field_update(head.value, kids[2])
			}
			return m.eval_field_access(head.value)
		}
	}
	// application: evaluate the operator with a frame that will then take the
	// arguments.
	mut nf := m.kont(.app_fn)
	nf.rest = id
	nf.env = m.env

	m.push(nf)
	m.goto(kids[0])
}

fn (m &Machine) is_update_marker(n blip.NodeId) bool {
	d := m.arena.node(n)
	// `:=` is a KEYWORD, not a symbol: the reader turns any token starting with a
	// colon into a keyword, so `:=` arrives as a keyword whose value is `=`.
	// Requiring a symbol here meant `(p.y := 99)` never matched, fell through to
	// the application path, and reported "cannot apply 2: not a function" -- the
	// field value being applied, which says nothing about `:=`.
	if d.tag == .kw {
		return d.value == '='
	}
	return d.tag == .sym && d.value == ':='
}

// eval_field_update evaluates `base.field := value`.
//
// Structs are immutable, so this builds a NEW instance and returns it; the
// original is untouched. That is the whole point of having `:=` at all: a `set!`
// on a field would make a struct quietly share state with everything that holds
// it.
//
// `base` is a NAME, not an expression. `(p.y := 1)` is the form the examples use
// and the reader produces that shape for it; `(mk).y := 1` is a different shape,
// and is not supported. Saying so here beats accepting half of it.
fn (mut m Machine) eval_field_update(what string, value_node blip.NodeId) ! {
	dot := what.last_index('.') or { return error('${what} is not a field update') }
	base_name := what[..dot]
	field := what[dot + 1..]
	base := m.envs.lookup(m.env, base_name) or {
		return error('unbound identifier: ${base_name} (in ${what})')
	}
	mut nf := m.kont(.field_k)
	nf.name = field
	nf.expr = m.form
	nf.acc = []blip.Value{}
	nf.acc << base
	m.push(nf)
	m.goto(value_node)
}

fn (mut m Machine) eval_field_access(what string) ! {
	dot := what.last_index('.') or { return error('${what} is not a field access') }
	base_name := what[..dot]
	field := what[dot + 1..]
	if v := m.envs.lookup(m.env, base_name) {
		m.val = m.field_of(v, field)!
		m.ret()
		return
	}
	return error('unbound identifier: ${base_name} (in field access ${what})')
}

// stability: internal
pub fn (m &Machine) field_of(v blip.Value, field string) !blip.Value {
	if v.tag == .struct_ {
		s := v.as_struct() or { return error(err.msg()) }
		if !s.has(field) {
			return error('${s.name} has no field ${field}')
		}
		return s.get(field)
	}
	if v.tag == .table || v.tag == .buffer {
		tbl := v.as_table() or { return error(err.msg()) }
		return tbl.get(field)
	}
	return error('cannot read field ${field} of ${printer.write(v)}')
}

// ----------------------------------------------------------------- RETURN

// step_return handles one value coming back. It returns false when the
// continuation stack is empty, which is the machine's answer.
//
// `!` is in the signature because applying a callable can fail -- a wrong arity,
// a keyword applied to something that is not a collection -- and a failure has
// to be a returned error. It used to be a panic, which unwound through the
// embedding host and killed it.
fn (mut m Machine) step_return() !bool {
	if m.kstack.len == 0 {
		return false
	}
	mut k := m.pop()
	match k.tag {
		.app_fn {
			kids := m.arena.kids_view(k.rest)
			if kids.len == 1 {
				// zero arguments
				m.form = k.rest
				m.apply_values(m.val, []blip.Value{})!
			} else {
				mut k2 := m.kont(.app_arg)
				k2.rest = k.rest
				k2.env = k.env
				k2.slot = 1
				k2.acc = []blip.Value{}
				k2.acc << m.val
				m.push(k2)
				m.env = k.env
				m.goto(kids[1])
			}
		}
		.app_arg {
			k.acc << m.val
			kids := m.arena.kids_view(k.rest)
			// acc holds [callee, arg1, ...]. Every argument is in place once
			// acc.len == kids.len, because kids[0] is the operator itself.
			// Testing k.slot instead double-counted and read past the end.
			if k.acc.len < kids.len {
				mut k2 := k
				k2.slot = k.acc.len
				m.push(k2)
				// Each argument is written in the CALLER's scope, not in
				// whatever scope a previous argument's evaluation left behind.
				m.env = k.env
				m.goto(kids[k.acc.len])
			} else {
				m.form = k.rest
				m.apply_values(k.acc[0], unsafe { k.acc[1..] })!
			}
		}
		.if_k {
			// kids[0] is the `if` itself, so the test is kids[1], the consequent
			// is kids[2], and the optional alternative is kids[3]. Using kids[1]
			// as the consequent re-evaluated the test as the answer, which made
			// `(if (= n 0) acc 1)` return the test's own value.
			kids := m.arena.kids_view(k.rest)
			// Restore the environment the branches were written in. Without this,
			// a branch evaluated after a function call sees that call's frame:
			// `(+ (f a) (g b))` would resolve `b` in f's scope.
			m.env = k.env
			if m.val.truthy() {
				m.goto(kids[2])
			} else if kids.len > 3 {
				m.goto(kids[3])
			} else {
				m.form = k.rest
				m.val = blip.nil_value()
				m.ret()
			}
		}
		.seq {
			kids := m.arena.kids_view(k.rest)
			// next is the statement after the one that just finished. It has to be
			// bounds-checked against kids.len, not against the popped slot:
			// slot+1 == kids.len means the sequence is finished.
			next := k.slot + 1
			if next < kids.len {
				mut k2 := k
				k2.slot = next
				if next + 1 < kids.len {
					m.push(k2)
				}
				m.env = k.env
				m.goto(kids[next])
			} else {
				m.ret()
			}
		}
		.define_k {
			m.form = k.expr
			// Restore the scope the `def` was WRITTEN in. Without this,
			// `(def g (make-thunk))` binds `g` inside the thunk's frame --
			// which is gone by the time anyone looks for it. It reported as
			// "unbound identifier: g" and was invisible to every tail-call test,
			// because a global def at top level has m.env == m.globals and
			// the frame the value came back in happens to be the wrong one only
			// when the value was produced by a call.
			m.env = k.env
			is_macro := m.is_macro_closure(m.val)
			m.envs.define(m.env, k.name, m.val)
			if k.name in m.macros && !is_macro {
				m.remove_macro(k.name)
			}
			m.val = blip.symbol(k.name)
			m.ret()
		}
		.set_k {
			m.form = k.expr
			// Same restoration as .define_k, and for the same reason:
			// `(set! x (f y))` must assign x in the scope it was written in, not
			// in f's frame.
			m.env = k.env
			if !m.envs.set(m.env, k.name, m.val) {
				// `set!` on a name that was never bound is an error, not a
				// silent no-op. The obvious alternative -- ignoring it -- turns a
				// typo into a value that quietly stays wrong for the rest of the
				// program.
				return error('set! cannot assign to unbound identifier: ${k.name}')
			}
			m.val = blip.nil_value()
			m.ret()
		}
		.and_k {
			if !m.val.truthy() {
				m.ret() // short-circuits, and the falsy value is the result
			} else {
				kids := m.arena.kids_view(k.rest)
				if k.slot < kids.len {
					mut k2 := k
					k2.slot = k.slot + 1
					m.push(k2)
					m.goto(kids[k.slot])
				} else {
					m.ret()
				}
			}
		}
		.or_k {
			if m.val.truthy() {
				m.ret()
			} else {
				kids := m.arena.kids_view(k.rest)
				if k.slot < kids.len {
					mut k2 := k
					k2.slot = k.slot + 1
					m.push(k2)
					m.goto(kids[k.slot])
				} else {
					m.ret()
				}
			}
		}
		.field_k {
			m.form = k.expr
			base := k.acc[0]
			if base.tag != .struct_ {
				return error('${k.name} := : ${printer.write(base)} is not a struct')
			}
			sv := base.as_struct() or { panic('unreachable: field_k checked .struct_') }
			if !sv.has(k.name) {
				return error('${sv.name} has no field ${k.name}')
			}
			next := sv.with(k.name, m.val)
			m.val = blip.Value{
				tag:     .struct_
				payload: next
			}
			m.ret()
		}
		.use_k {
			kids := k.clauses
			// An error result skips the body entirely, and the error IS the value of
			// the whole `use`. That is what makes `use` safe to chain: nothing after
			// a failure sees a half-bound name.
			if !is_result_of(m.val, 'ok') {
				m.ret()
				return true
			}
			parts := prims.seq(m.val) or {
				m.ret()
				return true
			}
			frame := m.envs.new_env(k.env)
			// parts[0] is the `ok` symbol, so the first value is parts[1].
			//
			// A single value is bound to the CALLEE's name: `(use (connect "h")
			// ...)` binds `conn`, which is what makes the stacked form in the
			// examples read as four flat lines. Several values have no single name
			// to bind to, so they are positional: r1, r2, ...
			//
			// The loop used to start at 1 and pass that same index to use_name,
			// which adds one again -- every result bound to r2, r3, ... and the
			// first result was unreachable.
			if parts.len == 2 {
				m.envs.define(frame, m.callee_name(kids[1]), parts[1])
			} else {
				mut idx := 0
				for pi := 1; pi < parts.len; pi++ {
					m.envs.define(frame, m.use_name(idx), parts[pi])
					idx++
				}
			}
			m.enter_clause_body(frame, m.make_begin(kids[2..]))!
			return true
		}
		.match_k {
			m.try_clauses(k, m.val)!
			return true
		}
		.guard_k {
			// The guard's bindings are already defined in the current frame. A true
			// guard enters the body; a false one puts `env` back to where the clause
			// list started and carries on from the NEXT clause.
			if m.val.truthy() {
				m.goto(k.rest)
				return true
			}
			mut next := k
			next.slot = k.slot + 1
			mut subj := blip.nil_value()
			if k.acc.len > 0 {
				subj = k.acc[0]
			}
			m.env = k.env
			m.try_clauses(next, subj)!
			return true
		}
		.try_k {
			// See eval_try for what each `slot` means.
			if k.slot == -1 {
				m.val = m.val2
				m.ret()
				return true
			}
			if k.slot == -3 {
				return m.try_finish(k, true)
			}
			if k.slot == -4 {
				// `#:finally` on the way out of a raise with no catch clause. The
				// message rode through val2 as a plain string.
				val2s := m.val2.as_string() or {
					panic('unreachable: val2 carries the raise message as a string')
				}
				return error('raised: ${val2s}')
			}
			next := k.slot + 1
			if next < k.clauses.len {
				mut k2 := k
				k2.slot = next
				m.push(k2)
				m.env = k.env
				m.goto(k.clauses[next])
				return true
			}
			// The last body form finished. The result goes to val2 so #:finally
			// cannot clobber it.
			m.val2 = m.val
			return m.try_finish(k, true)
		}
		.collect_k {
			// One element of a collection literal has finished. Keep it, move to the
			// next, and build the collection when the last one is in.
			mut k2 := k
			k2.acc << m.val
			kids := m.arena.kids_view(k.rest)
			next := k.slot + 1
			if next < kids.len {
				k2.slot = next
				m.push(k2)
				m.env = k.env
				m.goto(kids[next])
				return true
			}
			m.form = k.rest
			m.val = m.build_collection(k.rest, k2.acc)!
			m.ret()
			return true
		}
		.assert_k {
			if m.val.truthy() {
				m.val = blip.nil_value()
				m.ret()
				return true
			}
			return error('assertion failed: ${m.render_node(k.rest)}')
		}
		else {
			// .done is never pushed. Reaching it means the continuation stack was
			// corrupted by something that was not a Kont, which is a bug in this
			// interpreter rather than in the program -- so it is still an error
			// value, because the host must survive it either way.
			return error('machine: unexpected continuation ${k.tag}')
		}
	}

	return true
}

// -------------------------------------------------------------- application

// apply_all applies `all_in[0]` to the rest.
//
// Keyword application is the one non-obvious case. `(:a {:a 1})` is defined to
// mean `(:a {:a 1})` as a lookup, so a keyword in operator position is a key and
// the single argument is the collection. The alternative -- treating an
// unapplied keyword as nil, which is what the first version did -- turns the
// single most common Lisp idiom into a nil call.
// apply_values applies `callee` to `args`. Splitting the callee from the
// arguments at the signature (rather than packing them into one slice) avoids
// the per-call allocation that the old apply_all paid to rebuild an `all` slice
// on every application, including the empty-argument case.
fn (mut m Machine) apply_values(callee blip.Value, args []blip.Value) ! {
	match callee.tag {
		.closure {
			m.call_closure(callee.as_closure() or { return error(err.msg()) }, args)!
		}
		.primitive {
			m.call_primitive(callee.as_string() or { return error(err.msg()) }, args)!
		}
		.keyword, .string, .symbol {
			// A key used in operator position looks itself up in the one
			// argument. `(:a {:a 1})` and `(:a m)` are the same call.
			if args.len != 1 {
				return error('a key used as a function takes 1 argument, got ${args.len}')
			}
			m.val = m.lookup_key(callee.as_string() or { return error(err.msg()) }, args[0])!
			m.ret()
		}
		.table, .buffer {
			if args.len != 1 {
				return error('a table used as a function takes 1 argument, got ${args.len}')
			}
			if args[0].tag !in [.string, .symbol, .keyword] {
				return error('a table used as a function needs a string key, got ${printer.write(args[0])}')
			}
			m.val = m.lookup_key(args[0].as_string() or { return error(err.msg()) }, callee)!
			m.ret()
		}
		.array, .vector {
			if args.len != 1 || args[0].tag != .integer {
				return error('an array used as a function takes 1 integer argument')
			}
			data := (callee.as_vector() or { return error(err.msg()) }).data
			idx := args[0].as_int() or { return error(err.msg()) }
			if idx < 0 || idx >= data.len {
				return error('array index ${idx} out of range (length ${data.len})')
			}
			m.val = data[idx]
			m.ret()
		}
		else {
			return error('cannot apply ${printer.write(callee)}: not a function')
		}
	}
}

// lookup_key is the one collection lookup every callable-collection path shares.
// `key` is already a string; the caller has decided where it came from.
fn (mut m Machine) lookup_key(key string, coll blip.Value) !blip.Value {
	match coll.tag {
		.table, .buffer {
			return (coll.as_table() or { return error(err.msg()) }).get(key)
		}
		.array, .vector {
			vec := coll.as_vector() or { return error(err.msg()) }
			n := vec.data.len
			i := strconv.atoi(key) or {
				return error('a vector used as a function needs an integer key, got ${key}')
			}
			if i < 0 || i >= n {
				return error('array index ${i} out of range (length ${n})')
			}
			return vec.data[i]
		}
		else {
			return error('cannot look ${key} up in ${printer.write(coll)}')
		}
	}
}

fn (mut m Machine) call_closure(c &blip.Closure, args []blip.Value) ! {
	// Fast path: fixed-arity closures never mutate the argument slice, so the
	// clone is pure overhead (one array + N fat-Value copies per call). Only
	// labelled/rest calls need an owned slice.
	if c.opt_from < 0 && !c.rest {
		if args.len != c.arity {
			return error('${c.name}: expected ${c.arity} argument${plural(c.arity)}, got ${args.len}')
		}
		m.env = m.envs.new_frame(c.env, c.params, args)
		// TAIL CALL: no continuation pushed. The body runs with whatever remains,
		// so recursion in tail position does not grow the stack.
		m.goto(c.body)
		return
	}
	mut use_args := args.clone()
	if c.opt_from >= 0 {
		// The caller's scope is the environment the APPLICATION form was written in.
		// It is not m.env: after the last argument was evaluated, m.env is whatever
		// that argument's evaluation left behind, and a default evaluated there
		// would see the wrong names.
		use_args = m.fill_labels(c, args, m.kont_caller())!
	}
	// A trailing rest parameter, written `. name` in the parameter list, collects
	// the remaining arguments into a list. `c.arity` counts only the FIXED
	// parameters, so the arity check is "<=" rather than "==".
	if c.rest {
		if use_args.len < c.arity {
			return error('${c.name}: expected at least ${c.arity} argument${plural(c.arity)}, got ${use_args.len}')
		}
		rest_val := blip.list_from(use_args[c.arity..]).with_tree_origin(m.form_origin())
		mut names := c.params.clone()
		names << c.rest_name
		mut vals := use_args[..c.arity].clone()
		vals << rest_val
		m.env = m.envs.new_frame(c.env, names, vals)
		m.goto(c.body)
		return
	}
	if use_args.len != c.arity {
		return error('${c.name}: expected ${c.arity} argument${plural(c.arity)}, got ${use_args.len}')
	}
	m.env = m.envs.new_frame(c.env, c.params, use_args)
	// TAIL CALL: no continuation pushed. The body runs with whatever remains,
	// so recursion in tail position does not grow the stack.
	m.goto(c.body)
}

// eval_default evaluates one labelled parameter's default, with no arguments.
//
// The default is an arena NODE, not a value, so it needs the machine to evaluate.
// `call_value` applies a callable VALUE; this evaluates a FORM. Keeping them
// separate is why the two are not one function with a `?Value` parameter.
fn (mut m Machine) eval_default(n blip.NodeId, args []blip.Value) !blip.Value {
	mut a := []blip.Value{}
	for x in args {
		a << x
	}
	mut all := []blip.Value{}
	all << m.closure_from_form(n)
	for x in a {
		all << x
	}
	return m.call_value(all[0], all[1..])
}

// closure_from_form builds a zero-parameter-callable from a form, so eval_default
// can reuse call_value. `(lambda (v) v)` is the identity on values and this is
// the identity on forms.
fn (mut m Machine) closure_from_form(n blip.NodeId) blip.Value {
	return blip.new_closure([]string{}, n, m.env, 'default')
}

//
// The application frame is still on the stack when the callee is applied, so this
// is a peek rather than a stored field. A default expression must be evaluated
// there: `(connect m #:port (compute))` computes in the caller's scope, and
// `m.env` at this point is wherever the last argument left it.
fn (m &Machine) kont_caller() blip.EnvId {
	if m.kstack.len == 0 {
		return m.globals
	}
	return m.kstack[m.kstack.len - 1].env
}

// fill_labels rewrites a call with keyword arguments into positional order and
// supplies the defaults for anything left out.
//
// `(connect m #:port 9000)` against `(connect m #:host [h "localhost"] #:port [p
// 8080])` becomes `(m "localhost" 9000)`. Doing it here rather than at the call
// site is deliberate: by this point the callee is a value, so its labels are
// known, and the keyword arguments have already been evaluated -- which is right,
// because `(connect m #:port (compute))` must run `compute`.
fn (mut m Machine) fill_labels(c &blip.Closure, args []blip.Value, caller blip.EnvId) ![]blip.Value {
	mut slots := []blip.Value{}
	mut filled := []bool{}
	mut i := 0
	for i < c.params.len {
		slots << blip.nil_value()
		filled << false
		i++
	}
	mut a := 0
	for a < args.len {
		v := args[a]
		if v.tag == .keyword {
			vname := v.as_string() or { return error(err.msg()) }
			mut slot := -1
			mut j := c.opt_from
			for j < c.params.len {
				if c.opt_names[j - c.opt_from] == vname {
					slot = j
					break
				}
				j++
			}
			if slot < 0 {
				return error('${vname}: ${c.name} has no such labelled parameter')
			}
			if a + 1 >= args.len {
				return error('${vname}: needs a value')
			}
			if filled[slot] {
				return error('${c.name}: ${vname} was given twice')
			}
			slots[slot] = args[a + 1]
			filled[slot] = true
			a += 2
			continue
		}
		mut slot := -1
		mut j := 0
		for j < c.params.len {
			if !filled[j] {
				slot = j
				break
			}
			j++
		}
		if slot < 0 {
			return error('${c.name}: expected ${c.arity} argument${plural(c.arity)}, got ${args.len}')
		}
		slots[slot] = v
		filled[slot] = true
		a++
	}
	// Defaults, evaluated now, in the caller's scope.
	saved_env := m.env
	m.env = caller
	mut j := c.opt_from
	for j < c.params.len {
		if !filled[j] {
			d := c.opt_defaults[j - c.opt_from]
			if d == blip.no_default {
				m.env = saved_env
				return error('${c.name}: ${c.opt_names[j - c.opt_from]} is required')
			}
			one := []blip.Value{cap: 0}
			slots[j] = m.eval_default(d, one)!
		}
		j++
	}
	m.env = saved_env
	return slots
}

// plural keeps "expected 1 argument" and "expected 2 arguments" honest. The
// obvious alternative, always writing "arguments", reads as a typo in a message
// that exists precisely to be read under pressure.
fn plural(n int) string {
	return if n == 1 { '' } else { 's' }
}

// format_args renders a format string plus its arguments.
//
// Two directives, and the distinction between them is not decoration:
//
//	~a  the value as text, with a string shown raw        (like Clojure's ~a)
//	~s  the value as the reader would write it            (like Clojure's ~s)
//
// ~a rendering strings WITH quotes was wrong, and it made every greeting-style
// message in the examples come out as `Hello, "world".` -- because ~a is the
// directive for "any value", and quoting is what `print` does, not what a
// formatter does.
fn format_args(args []blip.Value) string {
	if args.len == 0 {
		return ''
	}
	mut fm := ''
	if args[0].tag in [.string, .symbol, .keyword, .primitive] {
		fm = args[0].as_string() or { panic('unreachable: format checked the tag') }
	} else {
		fm = printer.write(args[0])
	}
	mut out := []u8{}
	mut i := 0
	mut next := 1
	mut spare := ''
	for i < fm.len {
		c := fm[i]
		// `~` followed by a or s.
		if c == u8(126) && i + 1 < fm.len {
			which := fm[i + 1]
			if which == u8(97) || which == u8(115) {
				if next < args.len {
					spare = show_value(args[next], which == u8(115))
					next++
				}
				out << spare.bytes()
				i += 2
				continue
			}
		}
		out << c
		i++
	}
	return out.bytestr()
}

fn (mut m Machine) call_primitive(name string, args []blip.Value) ! {
	// Fast path for plain-table prims (+, -, car, ...): one map probe
	// instead of the ~30-arm builtin match below. The name sets are disjoint
	// (verified: no prims-table key is a machine builtin), so a table hit
	// takes exactly the path the tail lookup would take; ctx entries keep
	// override priority by falling through to the logic below.
	//
	// Two probes total on a hit (ctx miss + prims hit), one probe on a
	// ctx-shadowed name, instead of three (`!in` + `in` + index). The
	// slow path re-probes for the miss/error cases, which are cold.
	if name in m.ctx_prims {
		// Shadowed: fall through so the ctx entry wins below.
	} else if f := m.prims[name] {
		res := f(args) or { return error('${name}: ${err.msg()}') }
		m.val = res
		m.ret()
		return
	}
	// Capabilities gate machine builtins too (roadmap E2, fibers switch):
	// unregister_prim only removes table entries, and builtins never had
	// one. A disabled capability reports the same clean `unbound
	// identifier` a removed prim would. This sits AFTER the fast path so
	// an embedder re-registration (manifest < code) still wins: a name
	// the embedder put back in the table never reaches here.
	if feat := prim_capability(name) {
		if !m.applied_manifest.feature(feat) {
			return error('unbound identifier: ${name}')
		}
	}
	// Builtins that need to call back into the interpreter are handled here
	// rather than through the plain-function table.
	match name {
		'apply' {
			if args.len < 2 {
				return error('apply expects at least 2 arguments, got ${args.len}')
			}
			// (apply f a b) => (f a b); a trailing list argument is spliced.
			callee := args[0]
			mut call_args := []blip.Value{}
			mut i := 1
			for i < args.len {
				// Any sequence is spliced, not just a pair. `(apply + [1 2 3])`
				// used to splice nothing -- `[1 2 3]` is a .vector, the loop
				// below matched only .pair -- so apply_all was handed `(+)` and
				// returned 0. A sequence is a sequence whichever tag it wears.
				elems := prims.seq(args[i]) or {
					call_args << args[i]
					i++
					continue
				}
				for e in elems {
					call_args << e
				}
				i++
			}
			m.apply_values(callee, call_args)!
			return
		}
		'error' {
			// `error` BUILDS an error value; `raise` throws one. They are separate
			// because `(raise (error "area: unknown shape ~a" shape))` reads as one
			// expression, and because a value can be passed around before it is
			// raised. `error` used to abort on the spot, which made `raise`
			// unreachable and turned every raise site into an abort.
			m.val = blip.list_from([blip.symbol('err'), blip.string(format_args(args))])
			m.ret()
			return
		}
		// raise throws a value. The value may already be an `(err msg)` result -- which
		// is what `(raise (error "..."))` produces -- or a bare message.
		'raise' {
			// `raise` unwinds to the nearest `try` rather than aborting the
			// machine. With no `try` in sight it is an ordinary error, which is
			// what makes it safe at the top level of a program.
			//
			// The innermost frame wins, so `slot` is assigned on every hit and the
			// last one read after the loop.
			mut idx := -1
			for i in 0 .. m.kstack.len {
				if m.kstack[i].tag == .try_k {
					idx = i
				}
			}
			mut msg := ''
			if args.len == 1 && args[0].tag == .pair {
				parts := prims.seq(args[0]) or {
					return error('raise: an (err ...) value is not readable')
				}
				if parts.len > 1 {
					if parts[1].tag in [.string, .symbol, .keyword, .primitive] {
						msg = parts[1].as_string() or { return error(err.msg()) }
					} else {
						msg = printer.write(parts[1])
					}
				} else {
					msg = printer.write(args[0])
				}
			} else {
				msg = format_args(args)
			}
			if idx < 0 {
				return error('raised: ${msg}')
			}
			k := m.kstack[idx]
			m.kstack = m.kstack[..idx]
			if k.expr == blip.no_node {
				// No handler, so the error still propagates -- but #:finally runs
				// first, and `val2` carries the message through it.
				if k.rest == blip.no_node {
					return error('raised: ${msg}')
				}
				mut k2 := k
				k2.slot = -4
				m.val2 = blip.string(msg)
				m.push(k2)
				m.env = k.env
				m.goto(k.rest)
				return
			}
			m.val2 = blip.list_from([blip.symbol('err'), blip.string(msg)])
			return m.try_caught(k)
		}
		'format' {
			m.val = blip.string(format_args(args))
			m.ret()
			return
		}
		'print', 'println', 'display' {
			// `print` and `display` are VERBATIM: they write with no trailing
			// newline (roadmap A1.2, v2). `println` is the old `print` -- the
			// same joining, then the line ends. They are machine builtins
			// rather than table entries because they have to reach `host`
			// and `out`, which the prims table cannot see: PrimFn
			// deliberately takes only its arguments, so that prims and the
			// machine do not become mutually dependent.
			//
			// The line goes to the host AND to `out`. `out` is what a host
			// inspects afterwards; the host call is what makes a terminal show
			// anything at all. `print`/`display` use `host_write` (verbatim);
			// `println` uses `host_print` (one line). `m.out` collects one
			// fragment per call either way -- the newline is the host's
			// business -- and `blip test` joins the fragments before comparing.
			mut text := ''
			mut i := 0
			for i < args.len {
				if i > 0 {
					text += ' '
				}
				text += show_value(args[i], name != 'display')
				i++
			}
			m.out << text
			if name == 'println' {
				m.host.host_print(text)
			} else {
				m.host.host_write(text)
			}
			m.val = blip.nil_value()
			m.ret()
			return
		}
		'read-line' {
			// Read a line from the host. Brainfuck's `,` command needs this: it
			// reads a character and stores its value, and a line is the smallest
			// unit the host can read.
			line := m.host.host_read_line() or { '' }
			m.val = blip.string(line)
			m.ret()
			return
		}
		'gensym' {
			// Unhygienic macros need fresh names. Including the step counter
			// keeps them unique within one expansion run.
			m.val = blip.symbol('g${m.steps}')
			m.ret()
			return
		}
		'echo' {
			text := if args.len == 0 { '' } else { show_value(args[0], false) }
			m.host.host_print(text)
			if args.len == 0 {
				m.val = blip.nil_value()
			} else {
				m.val = args[0]
			}
			m.ret()
			return
		}
		'veb-route' {
			if args.len < 2 {
				return error('veb-route needs a path and a handler')
			}
			path := args[0].as_string() or { return error(err.msg()) }
			m.veb_route(path, args[1])
			m.val = blip.nil_value()
			m.ret()
			return
		}
		'yield' {
			// Green-continuation hook: passes its value through. Inside a
			// fiber it suspends instead: the value is recorded, the drive
			// loop exits at its next top, and `resume` harvests the
			// control state there. Yielding across a V-stack boundary
			// (a map callback, macro expansion) would abandon that
			// boundary's V frame on resume, so it is refused loudly.
			if args.len == 0 {
				m.val = blip.nil_value()
			} else {
				m.val = args[0]
			}
			if m.current_fiber >= 0 {
				if m.vdepth > 0 {
					return error('yield cannot cross a host boundary (map callback, macro expansion, generated code)')
				}
				m.suspend_val = m.val
				m.suspend_why = 'yield'
				m.suspended = true
			}
			m.ret()
			return
		}
		'spawn' {
			// A fiber is a thunk plus saved control state. Ids are never
			// reused: `resume` on a stale id fails instead of addressing
			// a stranger.
			if args.len != 1 {
				return error('spawn expects a thunk, got ${args.len} argument(s)')
			}
			if args[0].tag != .closure && args[0].tag != .primitive {
				return error('spawn expects a function, got ${printer.write(args[0])}')
			}
			id := m.fiber_seq
			m.fiber_seq++
			m.fibers[id] = Fiber{
				thunk:  args[0]
				status: 'ready'
			}
			m.val = blip.integer(i64(id))
			m.ret()
			return
		}
		'resume' {
			return m.fiber_resume(name, args)
		}
		'fiber-status' {
			if args.len != 1 {
				return error('fiber-status expects a fiber id, got ${args.len} argument(s)')
			}
			id := args[0].as_int() or { return error('fiber-status expects a fiber id, got ${printer.write(args[0])}') }
			fb := m.fibers[int(id)] or { return error('no such fiber: ${id}') }
			m.val = blip.keyword(fb.status)
			m.ret()
			return
		}
		'fiber-done?' {
			if args.len != 1 {
				return error('fiber-done? expects a fiber id, got ${args.len} argument(s)')
			}
			id := args[0].as_int() or { return error('fiber-done? expects a fiber id, got ${printer.write(args[0])}') }
			fb := m.fibers[int(id)] or { return error('no such fiber: ${id}') }
			m.val = blip.boolean(fb.status == 'done')
			m.ret()
			return
		}
		'module-paths' {
			// Modules as data (roadmap B5): the loaded set is an ordinary
			// list of paths, in load order, not hidden machine state. A
			// program can inspect what it stands on; the emitter notes
			// each inlined require the same way, so both engines agree.
			if args.len != 0 {
				return error('module-paths expects no arguments, got ${args.len}')
			}
			mut items := []blip.Value{}
			for p in m.loaded {
				items << blip.string(p)
			}
			m.val = blip.list_from(items)
			m.ret()
			return
		}
		// ---- higher-order sequences -------------------------------------
		//
		// These call a user closure, so they cannot live in the prims table:
		// PrimFn takes only its arguments and there is no way back into the
		// interpreter from there. That is the price of keeping prims and the
		// machine independent, and it is paid in one place rather than by giving
		// prims a machine reference.
		'map', 'filter', 'reject', 'for-each', 'vector-map' {
			return m.hof(name, args)
		}
		'keep' {
			// Removed in v2 (roadmap A2): `keep` duplicated `filter`.
			// Recipe if you miss it: (def keep filter).
			return error('`keep` was removed in v2; use `filter`')
		}
		'fold', 'reduce' {
			return m.fold(name, args)
		}
		'any?', 'every?' {
			return m.any_every(name, args)
		}
		'sort-by' {
			return m.sort_by(args)
		}
		// ---- Result ---------------------------------------------------
		'ok' {
			mut items := []blip.Value{}
			items << blip.symbol('ok')
			for a in args {
				items << a
			}
			m.val = blip.list_from(items)
			m.ret()
			return
		}
		'err' {
			mut items := []blip.Value{}
			items << blip.symbol('err')
			for a in args {
				items << a
			}
			m.val = blip.list_from(items)
			m.ret()
			return
		}
		'ok?', 'err?' {
			kind := if name == 'ok?' { 'ok' } else { 'err' }
			m.val = blip.boolean(is_result_of(args[0], kind))
			m.ret()
			return
		}
		'ok-value', 'err-value' {
			kind := if name == 'ok-value' { 'ok' } else { 'err' }
			if !is_result_of(args[0], kind) {
				return error('${name}: ${printer.write(args[0])} is not a (${kind} ...), it is a ${kind_of(args[0])}')
			}
			rest := prims.seq(args[0]) or { return error('${name}: ${err.msg()}') }
			mut i := 1
			if i < rest.len {
				m.val = rest[i]
			} else {
				m.val = blip.nil_value()
			}
			m.ret()
			return
		}
		'unwrap-or' {
			if is_result_of(args[0], 'ok') {
				rest := prims.seq(args[0])!
				if rest.len > 1 {
					m.val = rest[1]
				} else {
					m.val = blip.nil_value()
				}
			} else {
				m.val = args[1]
			}
			m.ret()
			return
		}
		'flatten-result' {
			// ok(ok(1)) => ok(1); ok(err('inner')) => err('inner'). One level of
			// flattening only, because a nested result deeper than that is a bug in
			// the caller rather than something to normalise silently.
			//
			// The flattened value is the INNER result, not a rebuilt pair carrying
			// the outer kind. Rebuilding is what made `(ok (ok 1))` come back as
			// itself: the code kept the outer `ok` and handed the inner value
			// straight through, so one level was peeled and then put back.
			if is_result_of(args[0], 'ok') {
				rest := prims.seq(args[0]) or { return error('flatten-result: ${err.msg()}') }
				if rest.len > 1 {
					inner := rest[1]
					if is_result_of(inner, 'ok') || is_result_of(inner, 'err') {
						m.val = inner
						m.ret()
						return
					}
				}
			}
			m.val = args[0]
			m.ret()
			return
		}
		'all-results' {
			mut vals := []blip.Value{}
			mut i := 0
			for i < args.len {
				if !is_result_of(args[i], 'ok') {
					// The FIRST error wins. Returning the last would make the result
					// depend on evaluation order in a way nobody can see.
					m.val = args[i]
					m.ret()
					return
				}
				rest := prims.seq(args[i])!
				if rest.len > 1 {
					vals << rest[1]
				}
				i++
			}
			m.val = blip.list_from([blip.symbol('ok'), blip.vector(vals)])
			m.ret()
			return
		}
		'map-result', 'try-result', 'lazy-map-result', 'lazy-unwrap' {
			return m.result_combinator(name, args)
		}
		else {}
	}

	if g := m.ctx_prims[name] {
		res := g(mut m, args) or { return error('${name}: ${err.msg()}') }
		m.val = res
		m.ret()
		return
	}
	f := m.prims[name] or { return error('unknown primitive: ${name}') }
	// Prims never mutate their argument slice (verified: no `args[i] =` or
	// `args <<` in vlib/blip/prims), and the caller's slice is discarded after
	// apply, so the copy is pure overhead (one array + N fat-Value copies per
	// prim call: every +, -, =, <, car, cdr, cons).
	res := f(args) or { return error('${name}: ${err.msg()}') }
	m.val = res
	m.ret()
}

// ------------------------------------------------------------ special forms

// stability: internal
pub fn special_form(name string) bool {
	match name {
		'quote', 'if', 'define', 'set!', 'lambda', 'fn', 'λ', 'begin', 'let', 'let*', 'letrec', 'and',
		'or', 'when', 'unless', 'cond', 'case', 'loop', 'dotimes', 'use', 'match', 'match*',
		'import', 'struct', 'struct-out', 'provide', 'require', 'let-assert', 'do', 'time',
		'assert', '->', '->>', '|>', 'as->', 'cond->', 'def', 'defmacro', 'define/contract', 'try',
		'macex', 'macex1', 'defined?' {
			return true
		}
		else {
			return false
		}
	}
}

fn (mut m Machine) eval_special(name string, id blip.NodeId, kids []blip.NodeId) ! {
	// Core forms first.
	match name {
		'quote' {
			if kids.len < 2 {
				return error('quote needs a form: (quote x)')
			}
			m.val = m.datum_to_value(kids[1])!
			m.ret()
			return
		}
		'if' {
			if kids.len < 3 {
				return error('if needs a test, a consequent, and optionally an alternative')
			}
			mut nf := m.kont(.if_k)
			nf.rest = id
			nf.env = m.env
			nf.env = m.env

			m.push(nf)
			m.goto(kids[1])
			return
		}
		'define' {
			// Removed in v2 (roadmap A2): `define` was `def` under a
			// longer name. Recipe: (define (f x) body) becomes (def (f x) body),
			// (define v expr) becomes (def v expr). Run `blip migrate` to rewrite.
			return error('`define` was removed in v2; use `def`')
		}
		'define/contract' {
			return m.eval_define_contract(kids)
		}
		'def' {
			// `def` is `define`. The examples use it to mean "introduce a name",
			// which is the same operation with a different connotation: `define` on
			// an existing name is a redefinition, `def` is not supposed to be.
			// blip does not enforce the difference -- a stricter language would warn
			// -- and this comment is where that decision is recorded.
			return m.eval_define(kids)
		}
		'defmacro' {
			return m.eval_defmacro(kids)
		}
		'macex1' {
			if kids.len != 2 {
				return error('macex1 needs one form: (macex1 (macro arg ...))')
			}
			m.val = m.macex1(kids[1])!
			m.ret()
			return
		}
		'macex' {
			if kids.len != 2 {
				return error('macex needs one form: (macex (macro arg ...))')
			}
			prev_swallow := m.swallow_errors
			m.swallow_errors = false
			m.val = m.macex(kids[1])!
			m.swallow_errors = prev_swallow
			m.ret()
			return
		}
		'set!' {
			if kids.len < 3 {
				return error('set! needs a name and a value: (set! name value)')
			}
			target := m.arena.node(kids[1])
			if target.tag != .sym {
				return error('set! needs a name')
			}
			mut nf := m.kont(.set_k)
			nf.name = target.value
			nf.expr = m.form
			nf.env = m.env
			m.push(nf)
			m.goto(kids[2])
			return
		}
		'lambda' {
			// Removed in v2 (roadmap A2): `lambda` was `fn` under a
			// longer name. Recipe: (lambda (x) body) becomes (fn [x] body).
			return error('`lambda` was removed in v2; use `(fn [x] body)`')
		}
		'defined?' {
			return m.eval_defined(kids)
		}
		'λ' {
			// Removed in v2 (roadmap A2) with `lambda`: the canonical
			// spelling is `fn`. Recipe: (λ [x] body) becomes (fn [x] body).
			return error('`λ` was removed in v2; use `(fn [x] body)`')
		}
		'fn' {
			// The one function form: `(fn [x] body)`. Internal transforms
			// build the same shape with a list parameter node, which this
			// path accepts exactly as the old `lambda` path did.
			if kids.len < 2 {
				return error('fn needs a parameter list: (fn [x] body)')
			}
			return m.eval_lambda([kids[0], m.make_begin(kids[1..2]),
				m.make_begin(kids[2..])])
		}
		'begin' {
			if kids.len == 1 {
				m.val = blip.nil_value()
				m.ret()
				return
			}
			if kids.len == 2 {
				// No sequence frame for a single expression, which is what makes
				// a tail call a tail call.
				m.goto(kids[1])
				return
			}
			// No frame for the LAST statement. A `begin` that always pushed one
			// made the final form a non-tail call, so a self-recursive loop grew
			// the continuation stack by one frame per iteration and stopped being
			// a loop at all. `next + 1 < kids.len` means "is there anything after
			// this statement"; if not, run it frame-free so it can tail-call.
			mut nf := m.kont(.seq)
			nf.rest = id
			nf.env = m.env
			nf.slot = 1
			if 2 < kids.len {
				m.push(nf)
			}
			m.goto(kids[1])
			return
		}
		'and', 'or' {
			if kids.len == 1 {
				m.val = blip.boolean(name == 'and')
				m.ret()
				return
			}
			tag := if name == 'and' {
				blip.KontTag.and_k
			} else {
				blip.KontTag.or_k
			}
			mut nf := m.kont(tag)
			nf.rest = id
			nf.env = m.env
			nf.slot = 1
			m.push(nf)
			m.goto(kids[1])
			return
		}
		else {}
	}

	// Derived forms: transform to core forms and evaluate the result. Doing it
	// this way means every derived form gets tail calls for free.
	match name {
		'let' {
			m.goto(m.transform_let(kids)!)
		}
		'let*' {
			if kids.len < 2 {
				return error('let* needs a binding group: (let* ([a 1]) body...)')
			}
			m.goto(m.transform_let_star(kids))
		}
		'letrec' {
			if kids.len < 2 {
				return error('letrec needs a binding group: (letrec ([a 1]) body...)')
			}
			m.goto(m.transform_letrec(kids))
		}
		'when' {
			// Removed in v2 (roadmap A2): statement `when` is gone; `#:when`
			// guards are unaffected. Recipe: (when c body...)
			// becomes (if c (begin body...)).
			return error('`when` was removed in v2; use `(if c (begin body...))`')
		}
		'unless' {
			if kids.len < 2 {
				return error('unless needs a test: (unless test body...)')
			}
			// (unless c body...) => (if c nil (begin body...))
			body := m.node_of('begin', kids[1..])
			m.goto(m.node_of('if', [kids[1], m.nil_node(), body]))
		}
		'cond' {
			m.goto(m.transform_cond(kids))
		}
		'case' {
			// Removed in v2 (roadmap A2): literal-`match` does the same job
			// with destructuring. Recipe: (case X [(a b) v] ...)
			// becomes (match X [(list a b) v] ...).
			return error('`case` was removed in v2; use `match` with literal patterns')
		}
		'loop' {
			if kids.len < 2 {
				return error('loop needs a variable: (loop i 0 test body...)')
			}
			m.goto(m.transform_loop(kids))
		}
		'dotimes' {
			m.goto(m.transform_dotimes(kids)!)
		}
		'use' {
			return m.eval_use(kids)
		}
		'import' {
			return m.eval_import(kids)
		}
		'try' {
			return m.eval_try(kids)
		}
		'do' {
			// Removed in v2 (roadmap A2): `do` was `begin` under another
			// name. Macros and programs emit `begin` now. A user macro
			// cannot bring it back (special forms win over macros), so
			// the recipe is `blip migrate`, not an alias.
			return error('`do` was removed in v2; use `begin`')
		}
		'match' {
			return m.eval_match(kids)
		}
		'match*' {
			if kids.len < 2 {
				return error('match* needs a subject: (match* x [pat body] ...)')
			}
			m.goto(m.transform_match_star(kids))
		}
		'let-assert' {
			m.goto(m.transform_let_assert(kids)!)
		}
		'struct' {
			return m.eval_struct(kids)
		}
		'struct-out' {
			// Only meaningful inside `provide`, where it expands to the constructor
			// and the accessors. On its own it is a no-op that still succeeds, so a
			// module can `provide` the same names twice without breaking.
			m.val = blip.nil_value()
			m.ret()
			return
		}
		'provide' {
			// `provide` documents a module's interface. Nothing reads it yet, so it
			// evaluates to nil rather than failing -- an unimplemented export list
			// should not stop the module loading.
			m.val = blip.nil_value()
			m.ret()
			return
		}
		'require' {
			return m.eval_require(kids)
		}
		'assert' {
			// (assert test "message") -- executable documentation. The message is
			// required, because "assertion failed" tells a reader nothing about which
			// of four hundred promises broke.
			if kids.len < 3 {
				return error('assert needs a test and a message: (assert test "what it promises")')
			}
			mut af := m.kont(.assert_k)
			af.env = m.env
			af.rest = kids[2]
			m.push(af)
			m.goto(kids[1])
			return
		}
		'->', '->>', '|>', 'as->', 'cond->' {
			return m.eval_pipe(name, kids)
		}
		else {
			return error('unimplemented special form: ${name}')
		}
	}
}

// eval_pipe threads a value through a series of forms.
//
// Three forms, because people arrive with different muscle memory, and the
// difference between them is WHICH SLOT the value lands in:
//
//	->    the value becomes the FIRST argument
//	->>   the value becomes the LAST argument
//	|>    either: if the next form is a call, the value goes in first; if it is not
//	      a call at all, it BECOMES a call on the value
//
// `->` and `->>` are macros over `|>`, not three independent implementations. They
// have to agree about what a "call" is, and three copies of that test is three
// places for it to drift.
fn (mut m Machine) eval_pipe(name string, kids []blip.NodeId) ! {
	if kids.len < 2 {
		return error('${name} needs a value to thread')
	}
	mut acc := kids[1]
	mut i := 2
	for i < kids.len {
		step := kids[i]
		// A pipe inside a pipe is SPLICED, not nested. `(->> x |> f |> g)` has to
		// thread x through f and then g, not call `|>` with two arguments.
		//
		// Without this, the inner `|>` received the outer form's value as its FIRST
		// argument -- so `f` ended up applied to nothing and the value ended up in
		// operator position. It reported "unbound identifier: >".
		d := m.arena.node(step)
		if d.tag == .list && m.is_pipe_head(step) {
			inner := m.arena.kids(step)
			mut j := 2
			for j < inner.len {
				acc = m.pipe_one(acc, inner[j], name)
				j++
			}
			i++
			continue
		}
		acc = m.pipe_one(acc, step, name)
		i++
	}
	m.goto(acc)
}

// is_pipe_head reports whether a form is one of the three threaders.
fn (m &Machine) is_pipe_head(n blip.NodeId) bool {
	kids := m.arena.kids(n)
	if kids.len == 0 {
		return false
	}
	h := m.arena.node(kids[0])
	return h.tag == .sym && h.value in ['->', '->>', '|>', 'as->', 'cond->']
}

// pipe_one threads `acc` through one step under `mode`.
fn (mut m Machine) pipe_one(acc blip.NodeId, step blip.NodeId, mode string) blip.NodeId {
	d := m.arena.node(step)
	// A `,echo` / bare symbol on the right of a pipe is a TAP: it is called on the
	// value and the value continues down the pipe.
	if d.tag == .sym && pipe_tap(d.value) {
		return m.pipe_through(acc, step, true)
	}
	mut slot := mode
	if mode == '|>' {
		slot = if m.is_call_form(step) { '->' } else { '->>' }
	}
	return m.pipe_through(acc, step, slot == '->>')
}

// pipe_through builds `(acc step)` when the value goes FIRST and `(step ... acc)`
// when it goes LAST.
//
// A bare symbol on the right is not a call, so there is nowhere to put a first
// argument: `(-> x f)` has to become `(f x)`, which is the LAST form. Treating a
// bare step as "thread last regardless" is the rule `|>` states explicitly, and
// it is the only one that leaves `(->> x | f)` meaning anything.
fn (mut m Machine) pipe_through(acc blip.NodeId, step blip.NodeId, last bool) blip.NodeId {
	d := m.arena.node(step)
	if d.tag != .list {
		return m.list_of([step, acc])
	}
	skids := m.arena.kids(step)
	if last {
		mut items := []blip.NodeId{}
		// An index loop, not `for s in skids`: the element type is a type alias from
		// another module and V 0.5.2 emits the unresolved name into the generated C.
		mut si := 0
		for si < skids.len {
			items << skids[si]
			si++
		}
		items << acc
		return m.list_of(items)
	}
	mut items := []blip.NodeId{}
	items << skids[0]
	items << acc
	mut j := 1
	for j < skids.len {
		items << skids[j]
		j++
	}
	return m.list_of(items)
}

// pipe_tap names that tap a pipeline instead of transforming it. `echo` is the
// documented one; `tap` and `debug` are accepted because they are the names
// people reach for, and a symbol on the right of a pipe is unambiguous anyway.
fn pipe_tap(name string) bool {
	return name in ['echo', 'tap', 'debug']
}

fn (m &Machine) is_call_form(n blip.NodeId) bool {
	return m.arena.node(n).tag == .list
}

fn (mut m Machine) eval_define(kids []blip.NodeId) ! {
	if kids.len < 2 {
		return error('define needs a name or a (name . params) list')
	}
	target := m.arena.node(kids[1])
	if target.tag == .sym {
		if kids.len < 3 {
			return error('define needs a value for ${target.value}')
		}
		mut nf := m.kont(.define_k)
		nf.name = target.value
		nf.expr = m.form
		nf.env = m.env
		m.push(nf)
		m.goto(kids[2])
		return
	}
	if target.tag == .list {
		sig := m.arena.kids(kids[1])
		if sig.len == 0 || m.arena.node(sig[0]).tag != .sym {
			return error('define needs a name')
		}
		fname := m.arena.node(sig[0]).value
		spec := m.parse_params(sig[1..], fname)!
		// The body is the forms AFTER the (name . params) signature, so it is
		// kids[2..] -- not sig[1..], which is the parameter list.
		//
		// A known type name in first body position with more forms after it
		// is the erased return annotation: `(def (add (x int)) int ...)`.
		// A bare symbol there with nothing after it is still the body --
		// `(def (id x) x)` -- and an unknown name is still a body form,
		// so an ordinary first form is never misread as a type.
		mut body_at := 2
		if kids.len > 3 && m.arena.node(kids[2]).tag == .sym
			&& blip.is_type_name(m.arena.node(kids[2]).value) {
			body_at = 3
		}
		body := m.apply_destructures(spec, m.make_begin(kids[body_at..]))
		m.envs.define(m.env, fname, m.make_closure(spec, body, m.env, fname))
		m.val = blip.symbol(fname)
		m.ret()
		return
	}
	return error('define needs a name or a (name . params) list')
}

// eval_define_contract evaluates `(define/contract (name args...) (->/c cs...)
// body...)`: a define whose arguments (and optionally result) are checked on
// every call. Racket-style, desugared rather than interpreted: the contract
// clause becomes `assert` forms at the top of the body (and, for a result
// contract, a `let` that binds the body's value, checks it, and returns it),
// and the rewritten form goes through the ordinary define path. Checking is
// therefore call-time evaluation like everything else -- a violation is an
// ordinary machine error naming the contract, never a dead process -- and
// tail calls survive exactly when no result contract wraps the body: leading
// asserts are non-tail prefix forms, while the result `let` is not.
//
// `(->/c c1 ... cn)` with n contracts over m parameters reads: n == m is
// domain-only, n == m+1 adds the last as the range. Anything else is a
// define-time error rather than a guessing game. Only simple parameter
// names contract: a destructured, rest, or labelled parameter has no single
// name to check, so those are refused up front with their reason attached.
fn (mut m Machine) eval_define_contract(kids []blip.NodeId) ! {
	if kids.len < 4 {
		return error('define/contract needs a signature, a (->/c ...) clause and a body: (define/contract (f x) (->/c even?) ...)')
	}
	sig_node := m.arena.node(kids[1])
	if sig_node.tag != .list {
		return error('define/contract needs a (name params) list to contract')
	}
	sig := m.arena.kids(kids[1])
	if sig.len == 0 || m.arena.node(sig[0]).tag != .sym {
		return error('define/contract needs a name')
	}
	fname := m.arena.node(sig[0]).value
	spec := m.parse_params(sig[1..], fname)!
	if spec.is_rest || spec.opt_from >= 0 || spec.destructures.len > 0 {
		return error('${fname}: contracts need simple parameter names (no rest, labelled, or destructured parameters)')
	}
	clause := m.arena.node(kids[2])
	if clause.tag != .list {
		return error('${fname}: define/contract needs a (->/c ...) contract clause')
	}
	ckids := m.arena.kids(kids[2])
	if ckids.len == 0 || m.arena.node(ckids[0]).tag != .sym
		|| m.arena.node(ckids[0]).value != '->/c' {
		return error('${fname}: define/contract needs a (->/c ...) contract clause')
	}
	contracts := ckids[1..]
	mut domain := contracts.clone()
	mut has_range := false
	if contracts.len == spec.names.len + 1 {
		has_range = true
		domain = contracts[..contracts.len - 1]
	} else if contracts.len != spec.names.len {
		return error('${fname}: ->/c has ${contracts.len} contracts for ${spec.names.len} parameters (one per argument, plus one for the result)')
	}
	mut newbody := []blip.NodeId{}
	mut ci := 0
	for ci < domain.len {
		arg := m.sym_node(spec.names[ci])
		test := m.call_node(contracts[ci], [arg])
		msg :=
			m.string_node('${fname}: contract violated: expected (${m.render_node(contracts[ci])} ${spec.names[ci]})')
		newbody << m.call_node(m.sym_node('assert'), [test, msg])
		ci++
	}
	origbody := kids[3..]
	if has_range {
		tmp := m.sym_node(m.fresh('contract'))
		test := m.call_node(contracts[contracts.len - 1], [tmp])
		msg :=
			m.string_node('${fname}: contract violated: result failed ${m.render_node(contracts[contracts.len - 1])}')
		chk := m.call_node(m.sym_node('assert'), [test, msg])
		bind := m.list_of([tmp, m.make_begin(origbody)])
		newbody << m.node_of('let', [m.list_of([bind]), chk, tmp])
	} else {
		for b in origbody {
			newbody << b
		}
	}
	mut rewritten := []blip.NodeId{}
	rewritten << kids[0]
	rewritten << kids[1]
	for b in newbody {
		rewritten << b
	}
	return m.eval_define(rewritten)
}

// eval_defined answers `(defined? name)`: whether the machine would resolve
// NAME as an identifier where the form itself appears. It is a special form
// because the name must NOT be evaluated -- evaluating it is exactly what turns
// "is this defined?" into "unbound identifier: name" -- and a primitive cannot
// do the lookup at all, because a prim never sees the machine's environment.
//
// The answer covers everything a bare reference resolves to: a binding, a
// primitive, or a machine builtin. It does NOT cover dotted names -- `p.x`
// resolves through field access, not identifier lookup, so a form asking after
// a field is a different question, one `has-key?` and `struct-ref` answer.
fn (mut m Machine) eval_defined(kids []blip.NodeId) ! {
	if kids.len != 2 {
		return error('defined? needs one name: (defined? nope)')
	}
	name := m.defined_name(kids[1])!
	// A literal resolves in eval_special before any environment lookup, so a
	// form asking after it gets the same answer a reference would.
	if name == 'nil' || name == 'none' || name == 'true' || name == 'false' {
		m.val = blip.boolean(true)
		m.ret()
		return
	}
	if found := m.envs.lookup(m.env, name) {
		_ = found
		m.val = blip.boolean(true)
		m.ret()
		return
	}
	m.val = blip.boolean(name in m.prims || name in m.ctx_prims || machine_builtin(name))
	m.ret()
}

// defined_name reads the NAME argument of `defined?`. A bare symbol is the
// ordinary spelling; the quoted spelling `(defined? 'name)` is accepted so a
// name carried in a value reads the same either way -- but the quote here is
// data, read out of the form, because none of `defined?`'s arguments are
// evaluated.
fn (mut m Machine) defined_name(id blip.NodeId) !string {
	node := m.arena.node(id)
	if node.tag == .sym {
		return node.value
	}
	// The reader-tagged quote `'name` is a wrapper whose only child is the
	// quoted form -- the same shape `quoted()` unwraps on the emitter side.
	if node.tag == .quoted {
		wrapped := m.arena.kids(id)
		if wrapped.len == 1 {
			return m.defined_name(wrapped[0])
		}
	}
	if node.tag == .list {
		kids := m.arena.kids(id)
		if kids.len == 2 && m.arena.node(kids[0]).tag == .sym
			&& m.arena.node(kids[0]).value == 'quote' {
			return m.defined_name(kids[1])
		}
	}
	return error('defined? needs a symbol name')
}

// ParamSpec is a parsed parameter list.
//
// `opt_from` is the index of the first labelled parameter, or -1. Labelled
// parameters are a TRAILING run -- `:name [default]` after a rest parameter could
// not be filled positionally at all -- so one index is enough and the keyword
// names and defaults are parallel arrays from there on.
pub struct ParamSpec {
pub mut:
	names        []string
	rest         string
	is_rest      bool
	opt_from     int = -1
	opt_names    []string
	opt_defaults []blip.NodeId
	// Destructuring parameters, in parameter order. Each binds a temporary -- the
	// name it was given in `names` -- and pulls names out of it with accessors
	// evaluated in the body.
	destructures []Destructure
}

// Destructure is one destructuring parameter: the temporary that receives the
// whole value, and the names pulled out of it.
pub struct Destructure {
pub mut:
	temp  blip.NodeId
	parts []Destructured
}

// apply_destructures wraps a body in the lambda nest that binds the names a
// destructuring parameter introduces.
//
//	(define (dist (struct Point x: px y: py)) (+ px py))
//	; becomes, in effect
//	(define (dist param_1)
//	  ((fn ([px py]) (+ px py)) (point-x param_1) (point-y param_1)))
//
// The nest is built with `nest_lets`, the same helper `let` uses, because the
// requirement is identical: the accessors must be evaluated in a scope where the
// temporary is already bound, and the body must stay in tail position.
fn (mut m Machine) apply_destructures(ps ParamSpec, body blip.NodeId) blip.NodeId {
	mut groups := []Group{}
	for d in ps.destructures {
		mut names := []blip.NodeId{}
		mut vals := []blip.NodeId{}
		for p in d.parts {
			names << p.name
			vals << p.accessor
		}
		groups << Group{
			params: names
			args:   vals
		}
	}
	if groups.len == 0 {
		return body
	}
	return m.nest_lets(groups, [body])
}

// no_default marks a labelled parameter with no default: a missing map entry and
// a nil NodeId look the same in V, so one of them has to mean something else.
pub const no_default = blip.NodeId(-2)

// parse_params accepts `(a b)`, `(a . b)` and the Racket-style `(fn [a b] ...)`
// spelling, which `fn` normalises before calling here.
//
// The dot form is a genuine dotted pair, not a two-element sequence: `.` alone
// is not a parameter. An earlier version appended `"."` and the rest name as two
// ordinary parameters, so `(define (f a . r) r)` had arity 3 and `(f 1 2 3)`
// bound `r` to `3`. That is the "rest parameters return 3" bug, and it was a
// parsing failure rather than a binding failure.
// is_erased_annotation reports whether `id` reads as an erased parameter
// annotation: a two-element list of symbols whose second names a type.
// `(x int)` binds `x`; `({:kind k} who)` and `(struct P ...)` do not read
// this way no matter what their second element happens to spell.
fn (m &Machine) is_erased_annotation(id blip.NodeId) bool {
	if m.arena.node(id).tag != .list {
		return false
	}
	kids := m.arena.kids(id)
	if kids.len != 2 {
		return false
	}
	if m.arena.node(kids[0]).tag != .sym || m.arena.node(kids[1]).tag != .sym {
		return false
	}
	return blip.is_type_name(m.arena.node(kids[1]).value)
}

// stability: internal
pub fn (mut m Machine) parse_params(plist []blip.NodeId, who string) !ParamSpec {
	mut spec := ParamSpec{
		names:        []string{}
		opt_names:    []string{}
		opt_defaults: []blip.NodeId{}
	}
	mut i := 0
	for i < plist.len {
		part := m.arena.node(plist[i])
		if part.tag == .list && m.is_erased_annotation(plist[i]) {
			// An erased annotation, `(name Type)`. It binds `name` exactly
			// as a bare symbol would; the type is for `blip check`, and
			// running the program never sees it.
			//
			// Only a two-symbol list whose second name is a known type
			// reads this way. Anything else parenthesised is still a
			// destructuring pattern, which is why this arm comes first:
			// a pattern that binds a variable called `int` would be
			// absurd, and an annotation that misspells its type falls
			// through to the pattern error below rather than silently
			// binding under a wrong understanding.
			an := m.arena.kids(plist[i])
			nm := m.arena.node(an[0]).value
			if nm in spec.names {
				return error('${who}: parameter ${nm} is named twice')
			}
			spec.names << nm
			i++
			continue
		}
		if part.tag == .list || part.tag == .table {
			// A destructuring parameter, `(struct Point x: px y: py)` or
			// `({:kind k} who)`. It binds one temporary, and the names come out of
			// it inside the BODY.
			//
			// The temporary is a real parameter rather than something computed at
			// the call site because the accessors have to be evaluated where the
			// temporary is already bound -- which is inside the body, not in the
			// caller's scope. The expansion is recorded here and applied by
			// `apply_destructures` once the body exists.
			//
			// Only the parenthesised and table forms destructure. A `[a b]` in a
			// `(fn [a b] ...)` parameter list is two ordinary parameters, and
			// treating a vector as a pattern would make every bracketed parameter
			// list a destructuring one.
			tmp := m.fresh('param')
			temp_node := m.sym_node(tmp)
			spec.names << tmp
			spec.destructures << Destructure{
				temp:  temp_node
				parts: m.destructuring(plist[i], temp_node)!
			}
			i++
			continue
		}
		if part.tag == .kw {
			// `#:name [default]` is a labelled parameter: the name after the colon
			// is the real one, and a caller may pass it by keyword.
			//
			// It is sugar over positional sugar -- `(connect #:port 9000)` becomes
			// `(connect m "localhost" 9000 30)` -- so nothing about calling a
			// closure changes. What does change is where the defaults are evaluated:
			// at the CALL, in the caller's scope, which is why they stay as arena
			// nodes in the closure rather than as values baked into it.
			//
			// The parser used to read `:host` as a parameter named ":host" and then
			// reject it as "not a name", which is how every labelled parameter in the
			// examples failed.
			if i + 1 >= plist.len {
				return error('${who}: ${m.render_node(plist[i])} needs a [name default] after it')
			}
			holder := m.arena.node(plist[i + 1])
			if holder.tag != .vector {
				return error('${who}: ${m.render_node(plist[i])} must be written ${m.render_node(plist[i])} [name default]')
			}
			inner := m.arena.kids(plist[i + 1])
			if inner.len != 1 && inner.len != 2 {
				return error('${who}: ${m.render_node(plist[i])} must be written [name default] or [default]')
			}
			mut nm_name := ''
			mut def := no_default
			if inner.len == 2 {
				nn := m.arena.node(inner[0])
				if nn.tag != .sym {
					return error('${who}: the parameter name in ${m.render_node(plist[i + 1])} is not a name')
				}
				nm_name = nn.value
				def = inner[1]
			} else {
				nm_name = part.value
				def = inner[0]
			}
			if spec.opt_from < 0 {
				spec.opt_from = spec.names.len
			}
			// The reader has already dropped the # and the :: #:port is a keyword
			// whose value is port, and the printer shows it back as :port. Storing
			// the value and not a reconstruction of the source spelling is what makes the
			// call-site comparison work -- the first version stored #port and compared
			// it against port, so every labelled argument was taken as positional.
			spec.opt_names << part.value
			spec.names << nm_name
			spec.opt_defaults << def
			i += 2
			continue
		}
		if part.tag != .sym {
			return error('${who}: parameter ${i} is not a name')
		}
		if part.value == '.' {
			if i + 2 != plist.len {
				return error('${who}: the dot must introduce the last parameter')
			}
			nm := m.arena.node(plist[i + 1])
			if nm.tag != .sym {
				return error('${who}: the dot needs a name after it')
			}
			spec.rest = nm.value
			spec.is_rest = true
			i += 2
			continue
		}
		mut dup := false
		mut seen := []string{}
		seen << spec.names
		for n in seen {
			if n == part.value {
				dup = true
			}
		}
		if dup {
			return error('${who}: parameter ${part.value} is named twice')
		}
		spec.names << part.value
		i++
	}
	if spec.is_rest {
		for n in spec.names {
			if n == spec.rest {
				return error('${who}: ${spec.rest} is both a fixed and a rest parameter')
			}
		}
	}
	return spec
}

fn (mut m Machine) eval_lambda(kids []blip.NodeId) ! {
	if kids.len < 2 {
		return error('fn needs a parameter list')
	}
	plist := m.arena.kids(kids[1])
	spec := m.parse_params(plist, 'fn')!
	body := m.apply_destructures(spec, m.make_begin(kids[2..]))
	m.val = m.make_closure(spec, body, m.env, 'fn')
	m.ret()
}

// make_closure builds the closure value for a parsed parameter list: variadic if
// there is a dot, labelled if there are `#:name` parameters, otherwise plain.
//
// One place, because a rest parameter and a labelled parameter are different
// constructors and picking the wrong one is silent: a labelled closure built by
// the plain constructor has arity 3 and rejects every call with two arguments.
// stability: internal
pub fn (mut m Machine) make_closure(spec ParamSpec, body blip.NodeId, env blip.EnvId, name string) blip.Value {
	if spec.opt_from >= 0 {
		return blip.labelled(spec.names, body, env, name, spec.opt_from, spec.opt_names,
			spec.opt_defaults).with_origin(m.form_origin())
	}
	if spec.is_rest {
		return blip.new_rest_closure(spec.names, spec.rest, body, env, name).with_origin(m.form_origin())
	}
	return blip.new_closure(spec.names, body, env, name).with_origin(m.form_origin())
}

// ------------------------------------------------------------- arena helpers

// fresh builds a name no source program can contain, for the helper bindings the
// transforms introduce. The loop variable doubles as the loop function's own name
// in user code -- `(loop i 0 ...)` names both `i` -- so the body's recursive call
// would otherwise resolve `i` to the integer parameter instead of the closure.
//
// The separator is UNDERSCORE, not a dot, and that is not cosmetic: `p.x` is a
// field access, so a generated name containing a dot is read as a field lookup of
// a name that does not exist. The first version used dots and every `use` and
// every `let` destructuring failed with "unbound identifier: use (in field access
// use.1)".
// stability: internal
pub fn (mut m Machine) fresh(base string) string {
	m.gensym++
	return base + '_' + m.gensym.str()
}

// stability: stable
pub fn (mut m Machine) sym_node(name string) blip.NodeId {
	return m.locate_node(m.arena.str_leaf(.sym, name))
}

// stability: stable
pub fn (mut m Machine) nil_node() blip.NodeId {
	return m.locate_node(m.arena.leaf(.nil))
}

// stability: stable
pub fn (mut m Machine) int_node(n i64) blip.NodeId {
	return m.locate_node(m.arena.int_leaf(.int, n))
}

// stability: stable
pub fn (mut m Machine) string_node(s string) blip.NodeId {
	return m.locate_node(m.arena.str_leaf(.str, s))
}

// list_of2 is list_of with the two lists zipped. Binding forms and argument lists
// are always written as pairs, and a helper that zips them keeps
// transform_let_assert and transform_use from each building the pair by hand.
// stability: stable
pub fn (mut m Machine) list_of2(names []blip.NodeId, vals []blip.NodeId) blip.NodeId {
	mut items := []blip.NodeId{}
	mut i := 0
	for i < names.len {
		items << m.list_of([names[i], vals[i]])
		i++
	}
	return m.list_of(items)
}

// node_of builds a list headed by the named symbol, followed by `tail`.
// stability: stable
pub fn (mut m Machine) node_of(head string, tail []blip.NodeId) blip.NodeId {
	mut items := []blip.NodeId{}
	items << m.sym_node(head)
	// An index loop, not `for t in tail`: see the note in pipe_through.
	mut ti := 0
	for ti < tail.len {
		items << tail[ti]
		ti++
	}
	return m.list_of(items)
}

// stability: stable
pub fn (mut m Machine) list_of(items []blip.NodeId) blip.NodeId {
	id := m.arena.open(.list)
	m.arena.finish(id, items)

	return m.locate_node(id)
}

// stability: stable
pub fn (mut m Machine) call_node(callee blip.NodeId, args []blip.NodeId) blip.NodeId {
	mut items := []blip.NodeId{}
	items << callee
	for a in args {
		items << a
	}
	return m.list_of(items)
}

// make_begin synthesises (begin e ...). A one-expression body is returned as-is,
// and that is exactly what keeps a tail call a tail call.
// stability: stable
pub fn (mut m Machine) make_begin(forms []blip.NodeId) blip.NodeId {
	if forms.len == 0 {
		return m.nil_node()
	}
	if forms.len == 1 {
		return forms[0]
	}
	return m.node_of('begin', forms)
}

// ----------------------------------------------------------------- match
fn (mut m Machine) eval_match(kids []blip.NodeId) ! {
	if kids.len < 2 {
		return error('match needs a subject and at least one clause')
	}
	mut nf := m.kont(.match_k)
	nf.rest = 0
	nf.slot = 0
	nf.clauses = []
	mut i := 2
	for i < kids.len {
		nf.clauses << kids[i]
		i++
	}
	nf.env = m.env
	m.push(nf)
	m.goto(kids[1])
}

// try_clauses walks the clause list from `k.slot`. It is called both when the
// subject first arrives and after a guard fails, which is why it takes the frame
// rather than being inlined twice.
fn (mut m Machine) try_clauses(k blip.Kont, subject blip.Value) ! {
	mut i := k.slot
	for i < k.clauses.len {
		clause := k.clauses[i]
		ckids := m.arena.kids(clause)
		if ckids.len == 0 {
			i++
			continue
		}
		mut pi := 0
		mut guard := blip.NodeId(-1)
		if m.arena.node(ckids[0]).tag == .kw && m.arena.node(ckids[0]).value == '#:when' {
			if ckids.len < 2 {
				return error('match: #:when needs a test')
			}
			guard = ckids[1]
			pi = 2
		}
		mut pattern := blip.NodeId(-1)
		if pi < ckids.len {
			pattern = ckids[pi]
			pi++
		}
		// `#:when` is ALSO accepted where the example writes it, after the
		// pattern: `[(list x) #:when (even? x) 'even]`. Only the leading position
		// used to be read, so a trailing guard was not ignored -- it was worse
		// than ignored: `#:when` and its test were evaluated as the first two
		// forms of the clause BODY, and the clause matched unconditionally. A
		// guard that silently does not guard is the most expensive kind of typo,
		// so both spellings are read now.
		if pi < ckids.len && m.arena.node(ckids[pi]).tag == .kw
			&& m.arena.node(ckids[pi]).value == '#:when' {
			if pi + 1 >= ckids.len {
				return error('match: #:when needs a test')
			}
			guard = ckids[pi + 1]
			pi += 2
		}
		// `else` as a clause head matches everything with no bindings.
		mut is_else := false
		if pattern != blip.NodeId(-1) {
			pd := m.arena.node(pattern)
			is_else = pd.tag == .sym && pd.value == 'else'
		}
		mut res := Matched{
			ok: true
		}
		if !is_else {
			res = m.match_pattern(pattern, subject)!
		}
		if res.ok {
			mut body := []blip.NodeId{}
			mut b := pi
			for b < ckids.len {
				body << ckids[b]
				b++
			}
			frame := m.envs.new_env(k.env)
			mut n := 0
			for n < res.binds.len {
				m.envs.define(frame, res.binds[n].name, res.binds[n].val)
				n++
			}
			if guard != blip.NodeId(-1) {
				// A guard is evaluated with the bindings in scope, and a false guard
				// discards them. They live in their own frame, so "discard" is just
				// putting `env` back.
				mut gf := m.kont(.guard_k)
				gf.env = k.env
				gf.slot = i
				gf.clauses = k.clauses
				gf.rest = m.make_begin(body)
				// The subject, so a false guard can carry on with the next clause
				// without re-evaluating anything.
				gf.acc = []blip.Value{}
				gf.acc << subject
				m.env = frame
				m.push(gf)
				m.goto(guard)
				return
			}
			return m.enter_clause_body(frame, m.make_begin(body))
		}
		i++
	}
	// Nothing matched.
	m.env = k.env
	m.val = blip.nil_value()
	m.ret()
}

// enter_clause_body evaluates a matched clause's body. The bindings' frame is the
// parent, and the body runs under a `seq` frame so that its LAST form is still a
// tail call. Reusing the `seq` handler rather than writing a second one is the
// point: `begin` already works out how not to push a frame for the last form.
fn (mut m Machine) enter_clause_body(frame blip.EnvId, body blip.NodeId) ! {
	bd := m.arena.node(body)
	if bd.tag != .list {
		m.env = frame
		m.goto(body)
		return
	}
	// body is make_begin output: either a bare single form or a `begin` node.
	// A bare form that is itself a list -- `(use (f) (+ r1 r2))`, `(use (f)
	// (let x 1 x))` -- is NOT a sequence and must not be destructured: the
	// head is the callee, not `begin`, so the sequence branches below would
	// evaluate the callee's pieces as expressions. Only a `begin`-headed list
	// has its head skipped.
	bkids := m.arena.kids(body)
	if bkids.len > 0 {
		head := m.arena.node(bkids[0])
		if head.tag != .sym || head.value != 'begin' {
			m.env = frame
			m.goto(body)
			return
		}
	}
	if bkids.len <= 1 {
		m.env = frame
		m.val = blip.empty_list()
		m.ret()
		return
	}
	if bkids.len == 2 {
		m.env = frame
		m.goto(bkids[1])
		return
	}
	mut nf := m.kont(.seq)
	nf.rest = body
	nf.env = frame
	nf.slot = 1
	m.env = frame
	m.push(nf)
	m.goto(bkids[1])
}

// match* => (match (list S1 S2 ...) [((list P1 P2 ...)) body] ...).
//
// A macro over `match`, and the desugaring is the interesting part: the subjects
// are collected into ONE list, so each is evaluated exactly once before any
// pattern is tested -- which is the guarantee Racket's own documentation warns
// implementers about -- and a clause matches only if EVERY pattern in it does.
// No new syntax, no new continuation tag.
fn (mut m Machine) eval_use(kids []blip.NodeId) ! {
	if kids.len < 2 {
		return error('use needs a call: (use (f x) body...)')
	}
	mut nf := m.kont(.use_k)
	nf.rest = blip.NodeId(0)
	nf.slot = 0
	nf.env = m.env
	nf.clauses = kids
	m.push(nf)
	m.goto(kids[1])
}

// callee_name is the name `use` binds a single result to. `(use (connect "h")
// body)` binds `conn`; `(use (f) body)` binds `f`. A form that is not a named
// call has no name, and the caller falls back to positional names.
fn (m &Machine) callee_name(call blip.NodeId) string {
	d := m.arena.node(call)
	if d.tag == .sym {
		return d.value
	}
	if d.tag == .list {
		kids := m.arena.kids(call)
		if kids.len > 0 {
			h := m.arena.node(kids[0])
			if h.tag == .sym {
				return h.value
			}
		}
	}
	return 'r1'
}

// use_bind_names are the names `use` binds. `r1`, `r2`, ... because the whole
// point of `use` is a body you can read without counting parens, and `r1` says
// "the first value the call returned" in a way `use_1` does not.
//
// They are ordinary symbols, so a body CAN refer to them by name. The earlier
// comment here claimed it could not, which was simply wrong -- nothing stops a
// reader from writing `r1` in a body.
fn (m &Machine) use_name(i int) string {
	return 'r' + (i + 1).str()
}

// ------------------------------------------------------------------ macros

// defmacro => an ordinary closure whose parameters are bound to the UNEVALUATED
// argument forms.
//
// Nothing here is hygienic and nothing pretends to be. A macro's expansion is
// code that will be spliced into the caller's context, so a macro that expands to
// a `let` over a name the caller also uses will capture it. `gensym` exists for
// exactly that and the examples use it.
//
// What makes it a macro rather than a function is only WHERE the arguments come
// from: `macex1` and `macex` build them as data instead of evaluating them. That
// is the whole design, and it is why a macro call is spelled `(macex (f ...))`
// rather than `(f ...)`: a bare call would have to evaluate its arguments first,
// which is the one thing a macro exists to avoid.
fn (mut m Machine) eval_struct(kids []blip.NodeId) ! {
	if kids.len < 3 {
		return error('struct needs a name and a field list: (struct Name (f1 f2))')
	}
	name_node := m.arena.node(kids[1])
	if name_node.tag != .sym {
		return error('struct needs a name')
	}
	name := name_node.value
	fl := m.arena.kids(kids[2])
	mut fields := []string{}
	mut i := 0
	for i < fl.len {
		d := m.arena.node(fl[i])
		if d.tag != .sym {
			return error('struct ${name}: field ${i} is not a name')
		}
		fields << d.value
		i++
	}
	mut mutable := false
	mut opaque := false
	i = 3
	for i < kids.len {
		d := m.arena.node(kids[i])
		if d.tag == .kw {
			// The reader has already dropped the `#` and the `:` from `#:mutable`,
			// so the keyword's value is `mutable`. Comparing against the source
			// spelling meant the option was never seen and `#:mutable` structs
			// generated no mutator at all.
			if d.value == 'mutable' {
				mutable = true
			}
			if d.value == 'opaque' {
				opaque = true
			}
		}
		i++
	}
	low := name.to_lower()
	mut src := ''
	mut params := []string{}
	mut quoted_fields := []string{}
	for f in fields {
		params << f
		quoted_fields << '"' + f + '"'
	}
	// The values are passed as SEPARATE arguments, not as one vector. They are
	// expanded here rather than in `__make-struct` because a struct of two fields
	// called with one argument is otherwise an arity error reported about a
	// primitive the user never wrote.
	src += '(def (${name} ${params.join(' ')}) (__make-struct (quote ${name}) (quote [${quoted_fields.join(' ')}]) ${params.join(' ')}))\n'
	src += '(def ${low}? (fn [v] (and (struct? v) (= (struct-name v) (quote ${name})))))\n'
	for f in fields {
		src += '(def ${low}-${f} (fn [v] (struct-ref v (quote ${f}))))\n'
		if mutable {
			src += '(def set-${low}-${f}! (fn [v x] (__struct-mutate! v (quote ${f}) x)))\n'
		}
	}
	if opaque {
		// An opaque struct's constructor exists but is not bound, so the smart
		// constructor is the only way in. The predicate and the accessors stay
		// public: they cannot make a value that does not exist.
		src =
			'(def ${name}__ctor (fn [${params.join(' ')}] (__make-struct (quote ${name}) (quote [${quoted_fields.join(' ')}]) ${params.join(' ')})))\n' +
			src
	}
	m.eval_generated(src) or {
		return error('struct ${name}: the generated definitions failed: ${err.msg()}')
	}
	m.val = blip.symbol(name)
	m.ret()
}

// ------------------------------------------------------------------ require

// require => load another file into THIS machine.
//
// `(require "lib/geometry.blip")` loads the file and its definitions land in the
// global frame, which is what makes them visible to the requirer. The filters --
// `only-in` and `prefix-in` -- are accepted and ignored, because implementing
// them means renaming what a file defines, which needs the file's forms rather
// than its evaluated result. A filter that silently does nothing would be worse
// than one that is visibly absent, so the documentation says so and this comment
// is the code that admits it.
// resolve_path makes a relative `require` relative to the file that required it,
// not to the process's working directory.
//
// `./x.blip` and `x.blip` therefore mean one thing -- the same module -- and a package
// can never be shadowed by an unrelated file of the same name sitting in whatever
// directory the program was started from. It is also why `load` records the
// source path it is running: this is the only consumer of it.
fn (mut m Machine) eval_try(kids []blip.NodeId) ! {
	if kids.len < 2 {
		return error('try needs a body')
	}
	mut body := []blip.NodeId{}
	mut catch := blip.no_node
	mut finally := blip.no_node
	mut i := 1
	for i < kids.len {
		d := m.arena.node(kids[i])
		if d.tag == .kw && (d.value == 'catch' || d.value == 'finally') {
			if i + 1 >= kids.len {
				return error('try: #:${d.value} needs ${if d.value == 'catch' {
					'a clause'
				} else {
					'a body'
				}}')
			}
			if d.value == 'catch' {
				catch = kids[i + 1]
			} else {
				finally = kids[i + 1]
			}
			i += 2
			continue
		}
		body << kids[i]
		i++
	}
	if body.len == 0 {
		return error('try needs a body')
	}
	mut tf := m.kont(.try_k)
	// Kont is ONE struct, so the frame has no room for three lists. The body
	// forms go in `clauses`, which is a []NodeId and is free here, and the two
	// clauses in `expr` and `rest`, which are NodeIds.
	tf.clauses = body
	tf.expr = catch
	tf.rest = finally
	tf.slot = 0
	tf.env = m.env
	m.push(tf)
	m.goto(body[0])
}

// try_finish is the tail of a `try` in every state: `#:finally` runs at most
// once, and whatever it evaluates is discarded in favour of the pending result.
fn (mut m Machine) try_finish(k blip.Kont, run_finally bool) !bool {
	if run_finally && k.rest != blip.no_node {
		mut k2 := k
		k2.slot = -1
		m.push(k2)
		m.env = k.env
		m.goto(k.rest)
		return true
	}
	m.val = m.val2
	m.ret()
	return true
}

// try_caught matches the error value against the catch clause and then finishes.
// The `try` frame is kept UNDER the match frame, so when the match body returns
// the frame is waiting in state -3 and runs `#:finally` itself.
fn (mut m Machine) try_caught(k blip.Kont) ! {
	mut cf := m.kont(.match_k)
	cf.env = k.env
	cf.slot = 0
	cf.clauses = [k.expr]
	mut k2 := k
	k2.slot = -3
	m.push(k2)
	m.push(cf)
	m.ret()
}

fn (m &Machine) empty_collection(id blip.NodeId) blip.Value {
	if m.arena.node(id).tag == .table {
		return blip.table({})
	}
	return blip.vector([]blip.Value{})
}

// eval_collection evaluates the elements of a vector, table or array literal.
//
// They used to be datum-converted wholesale, so `[target (+ 1 1)]` produced
// `[target ()]` -- the symbol stayed a symbol and a call form became an empty
// list. Every table in the standard library was therefore built out of symbol
// values, and `(ok {:host target})` yielded `:host target`.
//
// `collect_k` walks the elements left to right, so a literal costs one frame per
// element and the last element is still in tail position.
fn (mut m Machine) eval_collection(id blip.NodeId) ! {
	ekids := m.arena.kids(id)
	if ekids.len == 0 {
		m.val = m.empty_collection(id)
		m.ret()
		return
	}
	mut cf := m.kont(.collect_k)
	cf.rest = id
	cf.expr = id
	cf.slot = 0
	cf.acc = []blip.Value{}
	cf.env = m.env
	m.push(cf)
	m.goto(ekids[0])
}

// build_collection turns the evaluated elements of a literal into its value.
//
// Table keys are the exception: `:host` and `"host"` are keys, not expressions.
// Evaluating a key would make `{:host target}` look up a variable named `host`,
// and it would make the obvious spelling of a table unusable. Quote the table
// instead if a key really is a variable.
fn (mut m Machine) build_collection(id blip.NodeId, items []blip.Value) !blip.Value {
	tag := m.arena.node(id).tag
	if tag == .vector || tag == .array {
		return blip.vector(items)
	}
	if items.len % 2 != 0 {
		return error('a table literal needs an even number of elements, got ${items.len}')
	}
	mut pairs := map[string]blip.Value{}
	mut order := []string{}
	mut i := 0
	for i + 1 < items.len {
		key := items[i]
		ks := match key.tag {
			.keyword {
				key.as_string() or { return error(err.msg()) }
			}
			.string {
				key.as_string() or { return error(err.msg()) }
			}
			else {
				return error('a table literal needs keyword or string keys, got ${printer.write(key)}')
			}
		}

		if ks !in pairs {
			order << ks
		}
		pairs[ks] = items[i + 1]
		i += 2
	}
	if tag == .buffer {
		return blip.buffer_ordered(pairs, order)
	}
	return blip.table_ordered(pairs, order)
}

// is_destructuring reports whether a binding form's left side is a PATTERN rather
// than a name. `((list a b) value)` and `({:kind k} value)` destructure; `[a 1]`
// and `(a 1)` bind one name.
