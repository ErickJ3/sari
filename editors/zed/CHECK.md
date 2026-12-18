# Checking the Zed extension

Zed cannot run headless, so this is a manual check. It opens the same sample
package as `editors/check-nvim.sh`, a copy of `examples/stock` and
`packages/json`, and does the same four things. It takes about five minutes.

## Before you start

From the repository root, build `voxi`, check the grammar, and copy the sample
into a temporary directory:

```sh
opam exec -- dune build
editors/check-grammar.sh
work=$(mktemp -d)
mkdir -p "$work/examples" "$work/packages" "$work/examples/stock/.zed"
cp -R examples/stock "$work/examples/"
cp -R packages/json "$work/packages/"
echo '{ "format_on_save": "on" }' > "$work/examples/stock/.zed/settings.json"
PATH="$PWD/_build/install/default/bin:$PATH" zed "$work/examples/stock"
```

`check-grammar.sh` fails if the grammar at the `rev` in `extension.toml`
differs from `editors/tree-sitter-voxi`, or if a Neovim query differs from the
Zed query of the same name, so both editors highlight with the same grammar.
The `.zed/settings.json` turns on format on save for the copy only.

## Install

1. Run `zed: install dev extension` and pick `editors/zed` in this
   repository. If an older Voxi dev extension is installed, run
   `zed: rebuild dev extension` instead.
2. Open `main.voxi`. The status bar shows `Voxi` as the language and keywords,
   types and strings are coloured.
3. Run `debug: open language server logs` and pick `voxi`. The server is
   running and the binary is the one under `_build/install/default/bin`.

## The four actions

| Action          | Do                                                                                                   | Expect                                                                                         |
| --------------- | ---------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| Completion      | In `item`, delete `field` from `Read.field` on the `name = ...` line, leaving the cursor after `Read.` | The menu opens on its own and lists `field`, `list`, `text` and `int`. Undo the edit.         |
| Definition      | Put the cursor on `field` in `Read.field` and press F12 (`editor: go to definition`)                  | `packages/json/Json/Read.voxi` opens at `field : Text -> ...`                                   |
| References      | Put the cursor on `item` in `item value =` and run `editor: find all references`                        | The signature of `item` and `Read.list item` in `stock`. No line from the lambdas in `summary`. |
| Format on save  | Change `Ok (Item name count)` to `Ok    (Item   name count)` and save                                 | The line is back to `Ok (Item name count)` after the save.                                      |

When done, close the window and remove `$work`.
