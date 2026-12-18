#!/bin/sh
# Usage: native.sh [--release] run FILE [ARGS...] | native.sh [--release] test FILE
#
# Behaves like `voxi run` and `voxi test` for run.sh, with `run` going
# through the native backend: `voxi build --debug` into a temporary
# directory, then the executable. A debug build counts live objects and
# fails when any is left when main returns. With --release, `run` builds
# without --debug, the way programs ship. `test` stays interpreted. VOXI
# names the voxi command (default: voxi).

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
  "$directory/program" "$@"
  status=$?
  rm -rf "$directory"
  exit $status
  ;;
*) exec "$voxi" "$@" ;;
esac
