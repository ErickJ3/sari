set -eu
exec </dev/null
export CC="sh cc.sh" optimization curl

mkdir -p no-curl/curl
echo '#error unexpected curl dependency' > no-curl/curl/curl.h

check() {
  name=$1
  shift
  curl=
  case $name in net|fetch|forward|both) curl=-lcurl ;; esac
  if [ -z "$curl" ]; then CC="sh cc.sh --no-curl"; else CC="sh cc.sh"; fi
  sari build --emit-c "$@" "$name.sari" -o one
  sari build --emit-c "$@" --jobs 2 "$name.sari" -o split
  cmp one.c split.c
  ./one > actual
  cmp expected actual
  ./split > actual
  cmp expected actual

  set -- one.c split.units/*.c split.units/runtime.h
  if [ -z "$curl" ]; then
    if grep -E 'curl|sr_http_|sr_host_get\(|sr_host_get_all\(' "$@"; then exit 1; fi
  else
    test "$(sed -n '1p' one.c)" = '/* Uses libcurl for Net: link with -lcurl. */'
    test "$(grep -l 'curl/curl.h' split.units/*.[ch])" = split.units/owner.c
  fi
  case $name in
    process|callback|both)
      test "$(grep -l 'sr_process_run(' split.units/*.[ch])" = split.units/owner.c ;;
    *)
      if grep -E 'sr_process_|sr_span_of|wait4' "$@"; then exit 1; fi ;;
  esac
  cc -std=c11 -O0 -w split.units/*.c -o low -lm -pthread $curl
  ./low > actual
  cmp expected actual
}

for name in offline fetch process both net stdin callback forward; do
  sari run "$name.sari" > expected
  cat expected
  optimization=-O2
  check "$name"
  optimization=-O1
  check "$name" --debug
done
