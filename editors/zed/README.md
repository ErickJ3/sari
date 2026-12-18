# Sari for Zed

Syntax highlighting and the Sari language server for `.sari` files in
[Zed](https://zed.dev). The grammar lives next door in
`editors/tree-sitter-sari`.

## Install

In Zed, run `zed: install dev extension` from the command palette and pick
this `editors/zed` directory. The first install compiles the grammar to
WebAssembly and builds the extension with Rust, so it is slow and needs
network. Zed needs `rustup` for the Rust part.

Zed fetches the grammar from git, at the commit named in `extension.toml`:

```toml
[grammars.sari]
repository = "https://github.com/ErickJ3/voxi"
rev = "<commit that contains editors/tree-sitter-sari>"
path = "editors/tree-sitter-sari"
```

To try a grammar change before pushing it, point `repository` at your clone
and `rev` at a local commit:

```toml
repository = "file:///path/to/sari"
rev = "<local commit>"
```

Then run `zed: rebuild dev extension`, or reinstall it.

## Language server

The extension starts `sari lsp` from the `PATH` Zed sees in the project. It
gives diagnostics, hover, go to definition, completion and formatting
(`editor: format`).

Put `sari` on `PATH` in one of two ways, from the repository root:

```sh
dune build && dune install
```

installs it into the current opam switch, whose `bin` is on `PATH` once
`eval $(opam env)` has run. Or run `dune build` and add the build directory to
`PATH` in your shell profile, since Zed reads `PATH` from a login shell in the
project directory:

```sh
export PATH="/path/to/sari/_build/install/default/bin:$PATH"
```

If `sari` is missing, Zed shows "sari is not on PATH" in the language server
log. Restart the server with `editor: restart language server` after fixing
`PATH`.

## Changing the grammar

The grammar only has to be good enough for highlighting. It reads each line as
a flat run of tokens and picks out signatures, definitions, declarations and
variants. After editing `grammar.js`, run:

```sh
editors/check-grammar.sh
```

It regenerates `src/`, fails if the committed `src/` is stale, and parses every
`.sari` file under `examples/`, `std/` and `test/conformance/`, failing on any
syntax error. It also fails if the grammar at the `rev` in `extension.toml` is
not the one in the repository, or if a Neovim query differs from the Zed query
of the same name. It needs the `tree-sitter` CLI.

After a grammar change lands on `main`, point `rev` at that commit.

## Checking it

[CHECK.md](CHECK.md) is a five-minute manual check of install, completion,
go to definition, references and format on save on the sample package that
`editors/check-nvim.sh` uses for Neovim.
