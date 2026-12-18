#!/bin/sh
# Parses every Voxi file in the repository with the tree-sitter grammar and
# fails if any parse has an ERROR or MISSING node. Needs the tree-sitter CLI.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root/editors/tree-sitter-voxi"
tree-sitter generate --abi 14
git -C "$root" diff --exit-code -- editors/tree-sitter-voxi/src
find "$root/examples" "$root/std" "$root/test/conformance" -name '*.voxi' |
  xargs tree-sitter parse --quiet --stat
