#!/bin/sh
# Usage: native.sh [--release] run FILE [ARGS...] | native.sh [--release] test FILE
#
# Behaves like `voxi run` and `voxi test` for run.sh, with `run` going
# through the native backend: `voxi build --debug` into a temporary
# directory, then the executable. A debug build counts live objects and
# fails when any is left when main returns. With --release, `run` builds
# without --debug, the way programs ship. `test` stays interpreted. VOXI
# names the voxi command (default: voxi). With RC_STATS set to a file, a
# debug `run` appends the program's name and its reference counts there,
# leaving them out of its standard error.

voxi=${VOXI:-voxi}
mode=--debug
if [ "$1" = --release ]; then
  mode=
  shift
fi
case $1 in
run)
  shift
  file=$1
  shift
  directory=$(mktemp -d)
  "$voxi" build $mode "$file" -o "$directory/program" || {
    status=$?
    rm -rf "$directory"
    exit $status
  }
  if [ -n "${RC_STATS:-}" ] && [ -n "$mode" ]; then
    VOXI_RC_STATS=1 "$directory/program" "$@" 2>"$directory/err"
    status=$?
    counts='^voxi: [0-9]* allocated'
    grep -a "$counts" "$directory/err" | sed "s|^|$file |" >>"$RC_STATS"
    grep -av "$counts" "$directory/err" >&2
  else
    "$directory/program" "$@"
    status=$?
  fi
  rm -rf "$directory"
  exit $status
  ;;
*) exec "$voxi" "$@" ;;
esac
