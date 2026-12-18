#!/bin/sh
# Prints each argument in brackets, then acts on the first one:
#   exit N   exits with status N
#   signal N kills itself with signal N
#   sleep N  prints its pid to stderr, then sleeps N seconds as that pid
#   binary   prints a line, then one holding a byte that is not UTF-8
for argument; do printf '[%s]\n' "$argument"; done
case $1 in
  exit) exit "$2" ;;
  signal) kill -"$2" $$ ;;
  sleep) echo "$$" >&2; exec sleep "$2" ;;
  binary) printf 'ok\n\377\n' ;;
esac
