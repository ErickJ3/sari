#!/bin/sh
# Opens a copy of examples/stock in headless Neovim with the plugin in
# editors/nvim and checks completion, definition, references and format on
# save against this build's sari. Skips when nvim is not installed.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
if ! command -v nvim >/dev/null 2>&1; then
  echo "check-nvim: nvim not found, skipped"
  exit 0
fi
sari=${SARI:-$root/_build/install/default/bin/sari}
if [ ! -x "$sari" ]; then
  echo "check-nvim: $sari not found, run dune build first" >&2
  exit 1
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/examples" "$work/packages" "$work/xdg"
ln -s "$sari" "$work/bin/sari"
cp -R "$root/examples/stock" "$work/examples/stock"
cp -R "$root/packages/json" "$work/packages/json"

cd "$work/examples/stock"
PATH="$work/bin:$PATH" \
  XDG_CONFIG_HOME="$work/xdg" XDG_DATA_HOME="$work/xdg" \
  XDG_STATE_HOME="$work/xdg" XDG_CACHE_HOME="$work/xdg" \
  nvim --headless -i NONE -u "$root/editors/nvim/test/init.lua" \
  -c "luafile $root/editors/nvim/test/check.lua" main.sari
