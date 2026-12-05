# Getting started

Install blip, run your first program, scaffold a project. Five minutes, three commands.

## Install

macOS and Linux:

```
curl -fsSL https://metif12.github.io/blip/install.sh | bash
```

Windows (PowerShell):

```
irm https://metif12.github.io/blip/install.ps1 | iex
```

Debian/Ubuntu take the `.deb` from a release tag, Fedora/RHEL the `.rpm`:

```
sudo dpkg -i blip_<version>_amd64.deb
```

Plus AppImage, Flatpak, Snap, MSI, and the C library dist — every format on the [releases page](https://github.com/metif12/blip/releases). Or build from source with stock V 0.5.2, exactly as CI does:

```
v -cc gcc -path 'vlib|@vlib' -o blip main.v
```

See `CONTRIBUTING.md` for the full recipe.

## First run

```
blip run examples/01_basics.blip
```

Or start the REPL with a bare `blip` and type along with the [tour](tour.html):

```
$ blip
blip:1> (+ 1 2 3)
6
```

Scaffold a project:

```
blip new myproject
cd myproject
blip run main.blip
blip test main.blip
```

## The CLI, in brief

- `blip run` evaluates files in one machine; bare `blip` starts the REPL
- `blip test` checks the `;=>` expectations in a file
- `blip check` reports contract and type mismatches without running
- `blip build` compiles a program to a self-contained JavaScript module
- `blip fmt`, `blip vet`, `blip doc`, `blip lsp`, `blip new`, `blip pkg` cover formatting, linting, docs, editing, and packages

The full list is the [CLI reference](cli.html). Try the [playground](playground.html) for a zero-install taste, skim [blip in Y minutes](y-min.html) for the fast version, or read [status](status.html) for what is done and next.
