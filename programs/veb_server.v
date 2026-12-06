module main

import veb
import net.http
import blip.machine
import blip.host

struct App {
mut:
	machine &machine.Machine
}

struct Context {
	veb.Context
}

@['/']
pub fn (mut app App) index(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/', machine.veb_to_value(ctx.req.method.str(), ctx.req.url,
		ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/about']
pub fn (mut app App) about(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/about', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/getting-started']
pub fn (mut app App) getting_started(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/getting-started', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/tour']
pub fn (mut app App) tour(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/tour', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/cli']
pub fn (mut app App) cli(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/cli', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/embedding']
pub fn (mut app App) embedding(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/embedding', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/status']
pub fn (mut app App) status(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/status', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs']
pub fn (mut app App) docs(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/benchmarks']
pub fn (mut app App) benchmarks(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/benchmarks', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/y-min']
pub fn (mut app App) y_min(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/y-min', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/design']
pub fn (mut app App) docs_design(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/design', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/spellings']
pub fn (mut app App) docs_spellings(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/spellings', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/macros']
pub fn (mut app App) docs_macros(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/macros', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/macro-expansion']
pub fn (mut app App) docs_macro_expansion(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/macro-expansion', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/v-embedding']
pub fn (mut app App) docs_v_embedding(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/v-embedding', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/c-api']
pub fn (mut app App) docs_c_api(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/c-api', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/veb-bridge']
pub fn (mut app App) docs_veb_bridge(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/veb-bridge', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/wasm']
pub fn (mut app App) docs_wasm(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/wasm', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/v1-roadmap']
pub fn (mut app App) docs_v1_roadmap(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/v1-roadmap', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

@['/docs/v2-roadmap']
pub fn (mut app App) docs_v2_roadmap(mut ctx Context) veb.Result {
	resp := app.machine.veb_dispatch('/docs/v2-roadmap', machine.veb_to_value(ctx.req.method.str(),
		ctx.req.url, ctx.req.data))
	body := machine.value_to_veb_body(resp)
	return ctx.text(body)
}

fn main() {
	mut m := machine.new_standalone(host.ConsoleHost{})
	m.load('lib/std.blip') or { panic(err) }
	// Handlers render the same Markdown sources the static site uses, so
	// served pages and deployed pages cannot drift apart.
	m.run_str('(require "programs/markdown.blip")') or { panic(err) }
	m.run_str('(def (render-page title md-text base) (use (read-file "site/layout.html") (string-replace (string-replace (string-replace read-file "{{title}}" title) "{{body}}" (md-render (string-split md-text "\n"))) "{{base}}" base)))') or {
		panic(err)
	}
	m.run_str('(veb-route "/" (fn [req] (use (read-file "site/content/index.md") (render-page "blip — a Lisp dialect in V" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/about" (fn [req] (use (read-file "site/content/about.md") (render-page "About — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/getting-started" (fn [req] (use (read-file "site/content/getting-started.md") (render-page "Getting started — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/tour" (fn [req] (use (read-file "site/content/tour.md") (render-page "The tour — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/cli" (fn [req] (use (read-file "site/content/cli.md") (render-page "CLI reference — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/embedding" (fn [req] (use (read-file "site/content/embedding.md") (render-page "Embedding — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/status" (fn [req] (use (read-file "site/content/status.md") (render-page "Status — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs" (fn [req] (use (read-file "site/content/docs.md") (render-page "Docs — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/benchmarks" (fn [req] (use (read-file "site/content/benchmarks.md") (render-page "Benchmarks — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/y-min" (fn [req] (use (read-file "site/content/y-min.md") (render-page "Blip in Y minutes — blip" read-file ""))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/design" (fn [req] (use (read-file "docs/000-blip-design.md") (render-page "Language design — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/spellings" (fn [req] (use (read-file "docs/canonical-forms.md") (render-page "One spelling per idea — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/macros" (fn [req] (use (read-file "docs/macros-design.md") (render-page "Macros at emit time — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/macro-expansion" (fn [req] (use (read-file "docs/012-macro-auto-expansion.md") (render-page "Macro auto-expansion — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/v-embedding" (fn [req] (use (read-file "docs/embedding.md") (render-page "Embedding from V — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/c-api" (fn [req] (use (read-file "docs/c-lib.md") (render-page "C API — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/veb-bridge" (fn [req] (use (read-file "docs/p5-veb-bridge.md") (render-page "veb bridge — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/wasm" (fn [req] (use (read-file "docs/p8-wasm.md") (render-page "WASM backend — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/v1-roadmap" (fn [req] (use (read-file "docs/010-roadmap.md") (render-page "v1 roadmap (archive) — blip" read-file "../"))))') or {
		panic(err)
	}
	m.run_str('(veb-route "/docs/v2-roadmap" (fn [req] (use (read-file "docs/011-v2-roadmap.md") (render-page "v2 roadmap — blip" read-file "../"))))') or {
		panic(err)
	}

	mut app := &App{
		machine: m
	}

	for path in ['/', '/about', '/getting-started', '/tour', '/cli', '/embedding', '/status', '/docs', '/benchmarks', '/y-min', '/docs/design', '/docs/spellings', '/docs/macros', '/docs/macro-expansion', '/docs/v-embedding', '/docs/c-api', '/docs/veb-bridge', '/docs/wasm', '/docs/v1-roadmap', '/docs/v2-roadmap'] {
		// Stock 0.5.3 veb has no render_request test helper, so drive the
		// route methods with a hand-built context: same handlers a live
		// server would call, same assertions on what they write.
		mut ctx := Context{}
		ctx.req = http.Request{
			method: .get
			url:    path
		}
		match path {
			'/' { app.index(mut ctx) }
			'/about' { app.about(mut ctx) }
			'/getting-started' { app.getting_started(mut ctx) }
			'/tour' { app.tour(mut ctx) }
			'/cli' { app.cli(mut ctx) }
			'/embedding' { app.embedding(mut ctx) }
			'/status' { app.status(mut ctx) }
			'/docs' { app.docs(mut ctx) }
			'/benchmarks' { app.benchmarks(mut ctx) }
			'/y-min' { app.y_min(mut ctx) }
			'/docs/design' { app.docs_design(mut ctx) }
			'/docs/spellings' { app.docs_spellings(mut ctx) }
			'/docs/macros' { app.docs_macros(mut ctx) }
			'/docs/macro-expansion' { app.docs_macro_expansion(mut ctx) }
			'/docs/v-embedding' { app.docs_v_embedding(mut ctx) }
			'/docs/c-api' { app.docs_c_api(mut ctx) }
			'/docs/veb-bridge' { app.docs_veb_bridge(mut ctx) }
			'/docs/wasm' { app.docs_wasm(mut ctx) }
			'/docs/v1-roadmap' { app.docs_v1_roadmap(mut ctx) }
			'/docs/v2-roadmap' { app.docs_v2_roadmap(mut ctx) }
			else { panic('no route for ${path}') }
		}

		body := ctx.res.body
		// Verify the response contains the layout markers and content.
		if !body.contains('<!DOCTYPE html>') {
			panic('missing layout for ${path}')
		}
		// Stylesheet links are depth-relative ({{base}} in the layout):
		// root pages link assets/…, docs/ pages link ../assets/….
		want_css := if path.starts_with('/docs/') { 'href="../assets/style.css"' } else { 'href="assets/style.css"' }
		if !body.contains(want_css) {
			panic('missing stylesheet link for ${path}')
		}
		if path == '/' && !body.contains('<h1>blip</h1>') {
			panic('markdown was not rendered for ${path}')
		}
		println('response for ${path}: ${body.len} bytes, ok')
	}
	println('veb_server ok')
}
