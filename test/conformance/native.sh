#!/bin/sh
# Usage: native.sh run FILE [ARGS...] | native.sh test FILE
#
# Behaves like `voxi run` and `voxi test` for run.sh, with `run` going
# through the native backend: `voxi build --debug` into a temporary
# directory, then the executable. A debug build counts live objects and
# fails when any is left when main returns. VOXI names the voxi command
# (default: voxi).

voxi=${VOXI:-voxi}
case $1 in
run)
  shift
  file=$1
  shift
  directory=$(mktemp -d)
  "$voxi" build --debug "$file" -o "$directory/program" || {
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
