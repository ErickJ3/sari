#!/bin/sh
# Usage: guide.sh GUIDE.md
#
# Checks every ```voxi block of the guide with `voxi`, which must be on the
# PATH. A block whose info string is `voxi fragment` is skipped. Any other
# block is written alone to a fresh directory, as the file its info string
# names (```voxi Rates.voxi) or as guide.voxi, then run with `voxi run` when
# a line starts with `main :`, else checked with `voxi check`.
# When a ```text block follows the block with only blank lines between, the
# standard output and error together must equal it; otherwise the command
# must exit with 0. Every block must also be in the layout of `voxi fmt`.
# The ```console block that starts with `$ voxi --help` must show the real
# output of `voxi --help`, so a new command cannot miss the guide.
# Prints each block that fails with the differences, then a summary; exits 1
# if any failed.

guide=$1
blocks=$(mktemp -d)
awk -v dir="$blocks" '
  function finish() { close(file); state = "after" }
  state == "voxi" && /^```$/ { finish(); next }
  state == "voxi" { print > file; next }
  state == "text" && /^```$/ { close(file); state = ""; next }
  state == "text" { print > file; next }
  state == "after" && /^$/ { next }
  state == "after" && /^```text$/ {
    file = dir "/" n ".expected"; printf "" > file; state = "text"; next
  }
  { state = "" }
  /^```voxi( |$)/ {
    if ($2 == "fragment") next
    n++
    print FILENAME ":" NR > (dir "/" n ".where")
    print ($2 == "" ? "guide.voxi" : $2) > (dir "/" n ".name")
    close(dir "/" n ".where"); close(dir "/" n ".name")
    file = dir "/" n ".voxi"; printf "" > file; state = "voxi"
  }
' "$guide"

passed=0
failed=0
for block in "$blocks"/*.voxi; do
  [ -f "$block" ] || continue
  base=${block%.voxi}
  where=$(cat "$base.where")
  name=$(cat "$base.name")
  work=$(mktemp -d)
  cp "$block" "$work/$name"
  if [ "$name" = probe.voxi ]; then
    cp "$(dirname "$guide")/examples/links.voxi" "$work/Links.voxi"
  fi
  command=check
  grep -q '^main :' "$block" && command=run
  output=$(cd "$work" && voxi "$command" "$name" </dev/null 2>&1)
  status=$?
  ok=true
  if [ -f "$base.expected" ]; then
    printf '%s\n' "$output" >"$work/actual"
    [ -n "$output" ] || : >"$work/actual"
    if ! cmp -s "$base.expected" "$work/actual"; then
      ok=false
      echo "FAIL $where: voxi $command $name printed other output"
      diff "$base.expected" "$work/actual"
    fi
  elif [ "$status" != 0 ]; then
    ok=false
    echo "FAIL $where: voxi $command $name exited with $status"
    printf '%s\n' "$output"
  fi
  if [ "$name" = probe.voxi ]; then
    if ! (cd "$work" && voxi build --debug "$name" -o probe && ./probe </dev/null >native 2>&1); then
      ok=false
      echo "FAIL $where: could not build or run $name"
      [ ! -f "$work/native" ] || cat "$work/native"
    elif ! diff "$base.expected" "$work/native"; then
      ok=false
      echo "FAIL $where: native $name printed other output"
    fi
  fi
  if ! (cd "$work" && voxi fmt --check "$name" >/dev/null 2>&1); then
    ok=false
    echo "FAIL $where: $name is not formatted"
    (cd "$work" && voxi fmt "$name" | diff "$name" -)
  fi
  if $ok; then passed=$((passed + 1)); else failed=$((failed + 1)); fi
  rm -rf "$work"
done
awk '
  /^```console$/ { start = 1; next }
  start && /^\$ voxi --help$/ { inside = 1; start = 0; next }
  { start = 0 }
  inside && /^```$/ { exit }
  inside { print }
' "$guide" >"$blocks/help.expected"
voxi --help >"$blocks/help.actual" 2>&1
if [ -s "$blocks/help.expected" ] && cmp -s "$blocks/help.expected" "$blocks/help.actual"; then
  passed=$((passed + 1))
else
  failed=$((failed + 1))
  echo "FAIL $guide: the voxi --help block differs from voxi --help"
  diff "$blocks/help.expected" "$blocks/help.actual"
fi
rm -rf "$blocks"
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
