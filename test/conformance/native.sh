#!/bin/sh
# Usage: native.sh [--release] [--jobs N] run FILE [ARGS...]
#        native.sh [--release] [--jobs N] test FILE
#
# Behaves like `sari run` and `sari test` for run.sh, with `run` going
# through the native backend: `sari build --debug` into a temporary
# directory, then the executable. A debug build counts live objects and
# fails when any is left when main returns. With --release, `run` builds
# without --debug, the way programs ship. --jobs N passes on to `sari
# build`, which splits the program into C units. `test` stays interpreted. SARI
# names the sari command (default: sari). With RC_STATS set to a file, a
# debug `run` appends the program's name and its reference counts there,
# leaving them out of its standard error.

sari=${SARI:-sari}
mode=--debug
jobs=1
while :; do
  case $1 in
  --release) mode= && shift ;;
  --jobs) jobs=$2 && shift 2 ;;
  *) break ;;
  esac
done
case $1 in
run)
  shift
  file=$1
  shift
  directory=$(mktemp -d)
  "$sari" build $mode --jobs "$jobs" "$file" -o "$directory/program" || {
    status=$?
    rm -rf "$directory"
    exit $status
  }
  if [ -n "${RC_STATS:-}" ] && [ -n "$mode" ]; then
    SARI_RC_STATS=1 "$directory/program" "$@" 2>"$directory/err"
    status=$?
    counts='^sari: [0-9]* allocated'
    grep -a "$counts" "$directory/err" | sed "s|^|$file |" >>"$RC_STATS"
    grep -av "$counts" "$directory/err" >&2
  else
    "$directory/program" "$@"
    status=$?
  fi
  rm -rf "$directory"
  exit $status
  ;;
*) exec "$sari" "$@" ;;
esac
