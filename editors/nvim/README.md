# Voxi for Neovim

Needs Neovim 0.11 or later and `voxi` on your `PATH`.

## Install

With lazy.nvim, point a spec at this directory in your clone:

```lua
{ dir = "~/path/to/voxi/editors/nvim", lazy = false }
```

The plugin registers the `voxi` parser with nvim-treesitter (the `main`
branch) and points it at `editors/tree-sitter-voxi` in the same clone. Build
it once, and again after the grammar changes:

```vim
:TSInstall voxi
```

Without nvim-treesitter, build the parser yourself into a `parser/` directory
on the runtimepath:

```sh
cd editors/tree-sitter-voxi
tree-sitter build -o ../nvim/parser/voxi.so
```

## What works

- `.voxi` files get the `voxi` filetype, 2-space indentation with spaces, and
  `-- ` comments.
- Highlighting comes from tree-sitter when the parser is installed. The query
  is the one the Zed extension uses. Without the parser you get no colours and
  no error.
- `voxi lsp` starts for every Voxi buffer. It gives diagnostics, hover, go to
  definition, completion and formatting, so `vim.lsp.buf.format` and LazyVim's
  format on save both work.

## Checking it

```sh
opam exec -- dune build
editors/check-nvim.sh
```

opens a copy of `examples/stock` in headless Neovim with only this plugin and
`test/init.lua` loaded, and checks completion after `Read.`, go to definition
into `packages/json`, references and format on save against the `voxi` in
`_build`. It prints one line per check and skips when `nvim` is missing.
