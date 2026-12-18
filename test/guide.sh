#!/bin/sh
# Usage: guide.sh GUIDE.md
#
# Checks every ```sari block of the guide with `sari`, which must be on the
# PATH. A block whose info string is `sari fragment` is skipped. Any other
# block is written alone to a fresh directory, as the file its info string
# names (```sari Rates.sari) or as guide.sari, then run with `sari run` when
# a line starts with `main :`, else checked with `sari check`.
# When a ```text block follows the block with only blank lines between, the
# standard output and error together must equal it; otherwise the command
# must exit with 0. Every block must also be in the layout of `sari fmt`.
# The ```console block that starts with `$ sari --help` must show the real
# output of `sari --help`, so a new command cannot miss the guide.
# Prints each block that fails with the differences, then a summary; exits 1
# if any failed.

guide=$1
blocks=$(mktemp -d)
awk -v dir="$blocks" '
  function finish() { close(file); state = "after" }
  state == "sari" && /^```$/ { finish(); next }
  state == "sari" { print > file; next }
  state == "text" && /^```$/ { close(file); state = ""; next }
  state == "text" { print > file; next }
  state == "after" && /^$/ { next }
  state == "after" && /^```text$/ {
    file = dir "/" n ".expected"; printf "" > file; state = "text"; next
  }
  { state = "" }
  /^```sari( |$)/ {
    if ($2 == "fragment") next
    n++
    print FILENAME ":" NR > (dir "/" n ".where")
    print ($2 == "" ? "guide.sari" : $2) > (dir "/" n ".name")
    close(dir "/" n ".where"); close(dir "/" n ".name")
    file = dir "/" n ".sari"; printf "" > file; state = "sari"
  }
' "$guide"

passed=0
failed=0
for block in "$blocks"/*.sari; do
  [ -f "$block" ] || continue
  base=${block%.sari}
  where=$(cat "$base.where")
  name=$(cat "$base.name")
  work=$(mktemp -d)
  cp "$block" "$work/$name"
  if [ "$name" = probe.sari ]; then
    cp "$(dirname "$guide")/examples/links.sari" "$work/Links.sari"
  fi
  command=check
  grep -q '^main :' "$block" && command=run
  output=$(cd "$work" && sari "$command" "$name" </dev/null 2>&1)
  status=$?
  ok=true
  if [ -f "$base.expected" ]; then
    printf '%s\n' "$output" >"$work/actual"
    [ -n "$output" ] || : >"$work/actual"
    if ! cmp -s "$base.expected" "$work/actual"; then
      ok=false
      echo "FAIL $where: sari $command $name printed other output"
      diff "$base.expected" "$work/actual"
    fi
  elif [ "$status" != 0 ]; then
    ok=false
    echo "FAIL $where: sari $command $name exited with $status"
    printf '%s\n' "$output"
  fi
  if [ "$name" = probe.sari ]; then
    if ! (cd "$work" && sari build --debug "$name" -o probe && ./probe </dev/null >native 2>&1); then
      ok=false
      echo "FAIL $where: could not build or run $name"
      [ ! -f "$work/native" ] || cat "$work/native"
    elif ! diff "$base.expected" "$work/native"; then
      ok=false
      echo "FAIL $where: native $name printed other output"
    fi
  fi
  if ! (cd "$work" && sari fmt --check "$name" >/dev/null 2>&1); then
    ok=false
    echo "FAIL $where: $name is not formatted"
    (cd "$work" && sari fmt "$name" | diff "$name" -)
  fi
  if $ok; then passed=$((passed + 1)); else failed=$((failed + 1)); fi
  rm -rf "$work"
done
awk '
  /^```console$/ { start = 1; next }
  start && /^\$ sari --help$/ { inside = 1; start = 0; next }
  { start = 0 }
  inside && /^```$/ { exit }
  inside { print }
' "$guide" >"$blocks/help.expected"
sari --help >"$blocks/help.actual" 2>&1
if [ -s "$blocks/help.expected" ] && cmp -s "$blocks/help.expected" "$blocks/help.actual"; then
  passed=$((passed + 1))
else
  failed=$((failed + 1))
  echo "FAIL $guide: the sari --help block differs from sari --help"
  diff "$blocks/help.expected" "$blocks/help.actual"
fi
rm -rf "$blocks"
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
