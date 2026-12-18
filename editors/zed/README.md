# Voxi for Zed

Syntax highlighting for `.voxi` files in [Zed](https://zed.dev). The grammar
lives next door in `editors/tree-sitter-voxi`.

## Install

In Zed, run `zed: install dev extension` from the command palette and pick
this `editors/zed` directory. The first install compiles the grammar to
WebAssembly, so it is slow and needs network.

Zed fetches the grammar from git, at the commit named in `extension.toml`:

```toml
[grammars.voxi]
repository = "https://github.com/ErickJ3/voxi"
rev = "<commit that contains editors/tree-sitter-voxi>"
path = "editors/tree-sitter-voxi"
```

To try a grammar change before pushing it, point `repository` at your clone
and `rev` at a local commit:

```toml
repository = "file:///path/to/voxi"
rev = "<local commit>"
```

Then run `zed: rebuild dev extension`, or reinstall it.

## Changing the grammar

The grammar only has to be good enough for highlighting. It reads each line as
a flat run of tokens and picks out signatures, definitions, declarations and
variants. After editing `grammar.js`, run:

```sh
editors/check-grammar.sh
```

It regenerates `src/`, fails if the committed `src/` is stale, and parses every
`.voxi` file under `examples/`, `std/` and `test/conformance/`, failing on any
syntax error. It needs the `tree-sitter` CLI.
