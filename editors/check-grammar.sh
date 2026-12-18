#!/bin/sh
# Parses every Voxi file in the repository with the tree-sitter grammar and
# fails if any parse has an ERROR or MISSING node. Also fails if the grammar
# at the revision Zed fetches differs from this one, or if a Neovim query
# differs from the Zed query of the same name. Needs the tree-sitter CLI.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root/editors/tree-sitter-voxi"
tree-sitter generate --abi 14
git -C "$root" diff --exit-code -- editors/tree-sitter-voxi/src
rev=$(sed -n 's/^rev = "\(.*\)"$/\1/p' "$root/editors/zed/extension.toml")
git -C "$root" diff --exit-code "$rev" -- editors/tree-sitter-voxi/grammar.js editors/tree-sitter-voxi/src
for query in "$root"/editors/nvim/queries/voxi/*.scm; do
  cmp "$query" "$root/editors/zed/languages/voxi/$(basename "$query")"
done
find "$root/examples" "$root/std" "$root/test/conformance" -name '*.voxi' |
  xargs tree-sitter parse --quiet --stat
