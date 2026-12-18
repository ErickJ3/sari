#!/bin/sh
# Usage: run.sh VOXI [WORD...]
#
# Runs each program of this directory in a fresh copy of the directory:
# NAME.voxi as `VOXI [WORD...] run NAME.voxi ARGS`, and test_NAME.voxi as
# `VOXI [WORD...] test test_NAME.voxi`. ARGS come from NAME.args, read with
# shell quoting. NAME.setup, when present, runs first with sh in the copy.
# The standard input is NAME.in, or /dev/null without that file, so that no
# program waits on a terminal.
# A program passes when its standard output equals NAME.out, its standard
# error equals NAME.err (empty without that file), and its exit status
# equals NAME.exit (0 without that file). Prints each program that fails
# with the differences, then a summary; exits 1 if any failed.

suite=$(cd "$(dirname "$0")" && pwd)
passed=0
failed=0
for program in "$suite"/*.voxi; do
  name=$(basename "$program" .voxi)
  case $name in
  test_*) command=test ;;
  *) command=run ;;
  esac
  expected=0
  [ -f "$suite/$name.exit" ] && expected=$(cat "$suite/$name.exit")
  expected_errors=/dev/null
  [ -f "$suite/$name.err" ] && expected_errors="$suite/$name.err"
  arguments=
  [ -f "$suite/$name.args" ] && arguments=$(cat "$suite/$name.args")
  input=/dev/null
  [ -f "$suite/$name.in" ] && input="$suite/$name.in"
  work=$(mktemp -d)
  results=$(mktemp -d)
  cp -RL "$suite/." "$work"
  (
    cd "$work" || exit 125
    if [ -f "$name.setup" ]; then sh "$name.setup" || exit 125; fi
    eval "\"\$@\" $command \"$name.voxi\" $arguments"
  ) <"$input" >"$results/out" 2>"$results/err"
  status=$?
  if [ "$status" = "$expected" ] &&
    cmp -s "$results/out" "$suite/$name.out" &&
    cmp -s "$results/err" "$expected_errors"; then
    passed=$((passed + 1))
  else
    failed=$((failed + 1))
    echo "FAIL $name: exit $status, expected $expected"
    diff "$suite/$name.out" "$results/out"
    diff "$expected_errors" "$results/err"
  fi
  rm -rf "$work" "$results"
done
echo "$passed passed, $failed failed"
[ "$failed" = 0 ]
