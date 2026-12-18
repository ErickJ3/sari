#!/bin/sh
# Runs the benchmarks and records them in RESULTS/<short commit hash>.txt.
# VOXI names the compiler; it defaults to the dune build of this checkout.
set -eu

usage() {
  echo "usage: sh bench/run.sh [--results DIR] [--test-size] [--sanitize] [--no-interp] [--jobs N] [NAME...]" >&2
  exit 2
}

fail() {
  echo "bench: $*" >&2
  exit 1
}

here=$(cd "$(dirname "$0")" && pwd)
VOXI=${VOXI:-$here/../_build/default/bin/main.exe}
results=$here/results
size_file=size
sanitize=false
interp=true
jobs=1
while [ $# -gt 0 ]; do
  case $1 in
    --results) [ $# -ge 2 ] || usage; results=$2; shift 2 ;;
    --test-size) size_file=test-size; shift ;;
    --sanitize) sanitize=true; size_file=test-size; shift ;;
    --no-interp) interp=false; shift ;;
    --jobs) [ $# -ge 2 ] || usage; jobs=$2; shift 2 ;;
    -*) usage ;;
    *) break ;;
  esac
done
if [ $# -eq 0 ]; then
  for dir in "$here"/*/; do
    if [ -f "$dir/size" ]; then set -- "$@" "$(basename "$dir")"; fi
  done
fi
for name in "$@"; do
  [ -f "$here/$name/size" ] || fail "no benchmark $name"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

if $sanitize; then
  # Same flags as the @sanitize alias in test/dune.
  CC="cc -fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=all"
  ASAN_OPTIONS=detect_leaks=0
  export CC ASAN_OPTIONS
fi
cc=${CC:-cc}

build() {
  "$VOXI" build --jobs "$jobs" "$here/$1/$1.voxi" -o "$work/$1.native" ||
    fail "$1: voxi build failed"
  "$VOXI" build --debug --jobs "$jobs" "$here/$1/$1.voxi" -o "$work/$1.debug" ||
    fail "$1: voxi build --debug failed"
  $cc -O2 -o "$work/$1.c" "$here/$1/$1.c" -lm || fail "$1: cc failed"
}

# Runs a program and prints its checksum. Under the sanitizers any output on
# stderr is a report.
checksum() {
  status=0
  "$@" 2>"$work/err" || status=$?
  if [ $status -ne 0 ] || { $sanitize && [ -s "$work/err" ]; }; then
    cat "$work/err" >&2
    fail "$* failed with status $status"
  fi
}

agree() {
  [ "$2" = "$3" ] && [ "$3" = "$4" ] ||
    fail "checksums of $1 differ: $2, $3, $4"
}

if $sanitize; then
  for name in "$@"; do
    size=$(cat "$here/$name/test-size")
    build "$name"
    native=$(checksum "$work/$name.native" "$size")
    debug=$(checksum "$work/$name.debug" "$size")
    c=$(checksum "$work/$name.c" "$size")
    agree "$name built, built with --debug and in C" "$native" "$debug" "$c"
    echo "$name ok"
  done
  exit 0
fi

if /usr/bin/time -l true >/dev/null 2>&1; then
  time_flag=-l
else
  time_flag=-v
fi

# Runs a program 3 times and prints "CHECKSUM SECONDS MAX_RSS_KIB": the
# smallest wall time and the smallest peak memory of the 3 runs.
measure() {
  for run in 1 2 3; do
    /usr/bin/time $time_flag "$@" >"$work/out" 2>"$work/time" ||
      fail "$* exited with status $?"
    awk '
      / real / { seconds = $1 }
      /maximum resident set size/ { kib = $1 / 1024 }
      /Elapsed \(wall clock\)/ {
        n = split($NF, part, ":"); seconds = 0
        for (i = 1; i <= n; i++) seconds = seconds * 60 + part[i]
      }
      /Maximum resident set size/ { kib = $NF }
      END { printf "%.2f %d\n", seconds, kib }' "$work/time"
  done >"$work/runs"
  echo "$(cat "$work/out") $(sort -n "$work/runs" | awk 'NR == 1 { print $1 }') $(sort -n -k 2 "$work/runs" | awk 'NR == 1 { print $2 }')"
}

commit=$(git -C "$here" rev-parse --short HEAD) || fail "not in a git checkout"
file=$results/$commit.txt
mkdir -p "$results"

machine=$(sysctl -n machdep.cpu.brand_string 2>/dev/null ||
  awk -F': ' '/model name/ { print $2; exit }' /proc/cpuinfo 2>/dev/null || true)
{
  echo "commit   $commit"
  echo "date     $(date -u '+%Y-%m-%d %H:%M UTC')"
  echo "machine  ${machine:+$machine, }$(uname -m)"
  echo "os       $(uname -sr)"
  echo "cc       $($cc --version | head -n 1)"
  echo
  echo "Wall time in seconds is the best of 3 runs. Memory is the peak resident set size in KiB."
  echo
  printf '%-12s %-7s %9s %8s %8s\n' benchmark impl size seconds kib
} >"$work/times"
{
  echo
  echo "Reference counts of the --debug build, at the test size."
  echo
  printf '%-12s %9s %12s %12s %12s %12s\n' benchmark size allocated reused dups drops
} >"$work/counts"

for name in "$@"; do
  dir=$here/$name
  size=$(cat "$dir/$size_file")
  test_size=$(cat "$dir/test-size")
  echo "$name" >&2
  build "$name"

  measure "$work/$name.native" "$size" >"$work/measured"
  read -r native native_seconds native_kib <"$work/measured"
  measure "$work/$name.c" "$size" >"$work/measured"
  read -r c c_seconds c_kib <"$work/measured"
  if $interp; then
    measure "$VOXI" run "$dir/$name.voxi" "$size" >"$work/measured"
    read -r interp_checksum interp_seconds interp_kib <"$work/measured"
    agree "$name built, interpreted and in C" "$native" "$interp_checksum" "$c"
  else
    [ "$native" = "$c" ] || fail "checksums of $name built and in C differ: $native, $c"
  fi

  VOXI_RC_STATS=1 "$work/$name.debug" "$test_size" >/dev/null 2>"$work/err" ||
    fail "$name: the --debug build exited with status $?: $(cat "$work/err")"
  counts=$(awk '/^voxi: .* allocated/ { print $2, $4, $6, $8 }' "$work/err")
  [ -n "$counts" ] || fail "$name: no reference counts from the --debug build"

  {
    printf '%-12s %-7s %9s %8s %8s\n' "$name" native "$size" "$native_seconds" "$native_kib"
    if $interp; then
      printf '%-12s %-7s %9s %8s %8s\n' "$name" interp "$size" "$interp_seconds" "$interp_kib"
    fi
    printf '%-12s %-7s %9s %8s %8s\n' "$name" c "$size" "$c_seconds" "$c_kib"
  } >>"$work/times"
  printf '%-12s %9s %12s %12s %12s %12s\n' "$name" "$test_size" $counts >>"$work/counts"
done
cat "$work/times" "$work/counts" >"$file"
echo "wrote $file" >&2

previous=
for hash in $(git -C "$here" log --format=%h HEAD); do
  if [ "$hash" != "$commit" ] && [ -f "$results/$hash.txt" ]; then
    previous=$results/$hash.txt
    break
  fi
done
if [ -z "$previous" ]; then
  echo "No earlier commit has results to compare with."
  exit 0
fi

echo "Ratios to $(basename "$previous" .txt), new over old: below 1 is faster or smaller."
echo
awk '
  FNR == 1 { file++ }
  NF == 5 && ($2 == "native" || $2 == "interp" || $2 == "c") {
    key = $1 " " $2
    if (file == 1) { size[key] = $3; seconds[key] = $4; kib[key] = $5; old[$1] = 1; next }
    if (!(key in size) && ($1 in old)) next
    if (!(key in size)) ratio_s = ratio_k = "new"
    else if (size[key] != $3) ratio_s = ratio_k = "resized"
    else { ratio_s = ratio(seconds[key], $4); ratio_k = ratio(kib[key], $5) }
    printf "%-12s %-7s %8s %8s\n", $1, $2, ratio_s, ratio_k
  }
  function ratio(old, new) { return old > 0 ? sprintf("%.2f", new / old) : "-" }
  BEGIN { printf "%-12s %-7s %8s %8s\n", "benchmark", "impl", "time", "memory" }
' "$previous" "$file"
