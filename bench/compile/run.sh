#!/bin/sh
# Measures how long the compiler takes on a generated package and a single
# file, and records it in RESULTS/<short commit hash>.txt.
# SARI names the compiler and LSP_FRAME the LSP session driver; both default
# to the dune build of this checkout.
set -eu

usage() {
  echo "usage: sh bench/compile/run.sh [--results DIR] [--modules N] [--lines N] [--jobs N]" >&2
  echo "Builds run with --jobs N, default 1, and report the jobs, cc seconds" >&2
  echo "including linking, peak RSS in KiB when available, executable bytes" >&2
  echo "(exe_bytes) and cksum of stdout." >&2
  exit 2
}

fail() {
  echo "bench: $*" >&2
  exit 1
}

here=$(cd "$(dirname "$0")" && pwd)
SARI=${SARI:-$here/../../_build/default/bin/main.exe}
LSP_FRAME=${LSP_FRAME:-$here/../../_build/default/test/lsp/lsp_frame.exe}
results=$here/../results/compile
modules=50
lines=200
jobs=1
while [ $# -gt 0 ]; do
  case $1 in
    --results) [ $# -ge 2 ] || usage; results=$2; shift 2 ;;
    --modules) [ $# -ge 2 ] || usage; modules=$2; shift 2 ;;
    --lines) [ $# -ge 2 ] || usage; lines=$2; shift 2 ;;
    --jobs) [ $# -ge 2 ] || usage; jobs=$2; shift 2 ;;
    *) usage ;;
  esac
done
[ "$modules" -ge 2 ] || fail "--modules needs at least 2 modules"
case $SARI in /*) ;; *) SARI=$PWD/$SARI ;; esac
case $LSP_FRAME in /*) ;; *) LSP_FRAME=$PWD/$LSP_FRAME ;; esac
[ -x "$LSP_FRAME" ] || fail "no LSP driver at $LSP_FRAME; run dune build"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/generate.sh" "$work" "$modules" "$lines"
package=$work/package
leaf=Lib/M$modules.sari
other_leaf=Lib/M$((modules - 1)).sari

if /usr/bin/time -l true >/dev/null 2>&1; then
  time_flag=-l
elif /usr/bin/time -v true >/dev/null 2>&1; then
  time_flag=-v
else
  time_flag=
fi

timed_sari() {
  set -- "$SARI" "$@"
  if [ -n "$time_flag" ]; then set -- /usr/bin/time "$time_flag" "$@"; fi
  LC_ALL=C SARI_TIMINGS=1 "$@"
}

measure() {
  name=$1
  shift
  (cd "$package" && timed_sari "$@") \
    >"$work/out" 2>"$work/err" || {
    cat "$work/err" >&2
    fail "$name: sari $* failed"
  }
  c_bytes=-
  used_jobs=-
  exe_bytes=-
  checksum=-
  if [ "$1" = build ]; then
    used_jobs=$jobs
    c_bytes=$(wc -c <"$work/emitted.c" | tr -d ' ')
    exe_bytes=$(wc -c <"$work/emitted" | tr -d ' ')
    "$work/emitted" >"$work/stdout" || fail "$name: executable failed"
    checksum=$(cksum <"$work/stdout")
    checksum=${checksum%% *}
    rm -rf "$work/emitted.c" "$work/emitted" "$work/emitted.units"
  fi
  awk -v name="$name" -v c_bytes="$c_bytes" -v jobs="$used_jobs" \
      -v exe_bytes="$exe_bytes" -v checksum="$checksum" '
    BEGIN { kib = "-" }
    /maximum resident set size/ { kib = int($1 / 1024) }
    /Maximum resident set size/ { kib = $NF }
    $1 == "timing" && $2 == "total" { total = $3 }
    $1 == "timing" && $2 == "peak-heap" { heap = $3 }
    $1 == "timing" && $6 ~ /^call/ {
      phase[$2] = $3
      if ($2 == "loading") loads = $5
    }
    function get(p) { return p in phase ? phase[p] : "-" }
    END {
      printf "%-13s %8s %8s %6s %8s %8s %8s %8s %8s %6s %9s %4s %9s %10s\n", name, total,
        kib, heap, get("loading"), get("typing"), get("lowering"),
        get("emission"), get("cc"), loads, c_bytes, jobs, exe_bytes, checksum
    }' "$work/err"
}

# The row of the fastest run measured into $work/runs, which it empties.
fastest() {
  sort -n -k 2 "$work/runs" | head -n 1
  rm "$work/runs"
}

edit() {
  printf '\nedit%s : Int -> Int\nedit%s n = n + %s\n' "$2" "$2" "$2" >>"$package/$1"
}

cases() {
  measure check-cold check .
  for run in 1 2 3; do measure check check . >>"$work/runs"; done
  fastest
  for run in 1 2 3; do
    edit "$leaf" "$run"
    measure check-leaf check . >>"$work/runs"
  done
  fastest
  for run in 1 2 3; do
    edit Shared.sari "$run"
    measure check-shared check . >>"$work/runs"
  done
  fastest
  sh "$here/generate.sh" "$work" "$modules" "$lines"
  for run in 1 2 3; do
    measure build build main.sari --jobs "$jobs" --emit-c -o "$work/emitted" \
      >>"$work/runs"
  done
  fastest
  for run in 1 2 3; do
    measure single-check check ../single.sari >>"$work/runs"
  done
  fastest
  for run in 1 2 3; do
    measure single-build build ../single.sari --jobs "$jobs" --emit-c \
      -o "$work/emitted" \
      >>"$work/runs"
  done
  fastest
}

# A file's text as a JSON string, without the quotes.
json_text() {
  awk '{ gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); printf "%s\\n", $0 }' "$1"
}

open_document() {
  printf '{"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://%s/%s","languageId":"sari","version":1,"text":"%s"}}}\n' \
    "$package" "$1" "$(json_text "$package/$1")"
}

change_document() {
  cp "$package/$1" "$work/changed"
  printf '\nedited : Int -> Int\nedited n = n + 1\n' >>"$work/changed"
  printf '{"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://%s/%s","version":2},"contentChanges":[{"text":"%s"}]}}\n' \
    "$package" "$1" "$(json_text "$work/changed")"
}

# An editor opens main, Shared, the root module and two leaves, then edits
# one leaf and then Shared. Each refresh prints a row: the event, the
# documents rechecked, the documents open and the seconds it took.
lsp_session() {
  {
    echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}'
    echo '{"jsonrpc":"2.0","method":"initialized","params":{}}'
    open_document main.sari
    open_document Shared.sari
    open_document Lib/M1.sari
    open_document "$other_leaf"
    open_document "$leaf"
    change_document "$leaf"
    change_document Shared.sari
    echo '{"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}'
    echo '{"jsonrpc":"2.0","method":"exit","params":null}'
  } >"$work/script"
  SARI_TIMINGS=1 "$LSP_FRAME" "$SARI" lsp <"$work/script" >"$work/lsp" ||
    fail "the LSP session exited with status $?"
  awk '
    BEGIN {
      split("open-main open-shared open-root open-other open-leaf edit-leaf edit-shared", event, " ")
    }
    $1 == "stderr:" && $2 == "timing" && $3 == "refresh" && $6 == "rechecked" {
      n++
      printf "%-13s %9s %6s %8s\n", event[n], $7, $9, $4
    }' "$work/lsp"
}

commit=$(git -C "$here" rev-parse --short HEAD) || fail "not in a git checkout"
file=$results/$commit.txt
mkdir -p "$results"

machine=$(sysctl -n machdep.cpu.brand_string 2>/dev/null ||
  awk -F': ' '/model name/ { print $2; exit }' /proc/cpuinfo 2>/dev/null || true)
echo "package of $modules modules" >&2
{
  echo "commit   $commit"
  echo "date     $(date -u '+%Y-%m-%d %H:%M UTC')"
  echo "machine  ${machine:+$machine, }$(uname -m)"
  echo "os       $(uname -sr)"
  echo "cc       $(${CC:-cc} --version | head -n 1)"
  echo "package  $modules modules of $lines lines, $(cat "$package"/*.sari "$package"/Lib/*.sari | wc -l | tr -d ' ') lines in all"
  echo
  echo "Seconds are the total that SARI_TIMINGS reports, the best of 3 runs except"
  echo "check-cold. kib is peak RSS from /usr/bin/time when available. heap is"
  echo "sari's peak heap in MiB. Phase times are in seconds. cc includes linking."
  echo "loads counts programs loaded and jobs is sari build --jobs. c_bytes and"
  echo "exe_bytes measure emitted C (one file) and executable size. checksum is"
  echo "cksum of stdout."
  echo
  printf '%-13s %8s %8s %6s %8s %8s %8s %8s %8s %6s %9s %4s %9s %10s\n' \
    case seconds kib heap loading typing lowering emission cc loads c_bytes jobs exe_bytes checksum
  cases
  echo
  echo "LSP refreshes, the best of 3 sessions: documents rechecked of those open."
  echo
  printf '%-13s %9s %6s %8s\n' event rechecked open seconds
  for run in 1 2 3; do lsp_session >>"$work/runs"; done
  awk '
      !($1 in best) { order[++n] = $1 }
      !($1 in best) || $4 < best[$1] { best[$1] = $4; row[$1] = $0 }
      END { for (i = 1; i <= n; i++) print row[order[i]] }' "$work/runs"
} >"$work/results"
mv "$work/results" "$file"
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
  FNR == 1 { file++; section = "" }
  $1 == "case" || $1 == "event" { section = $1; next }
  section == "case" && (NF == 11 || NF == 14) {
    if (file == 1) { seconds[$1] = $2; kib[$1] = $3; c[$1] = $11; next }
    if (!($1 in seconds)) next
    printf "%-13s %8s %8s %8s\n", $1, ratio(seconds[$1], $2), ratio(kib[$1], $3),
      ratio(c[$1], $11)
  }
  section == "event" && NF == 4 {
    if (file == 1) { rechecked[$1] = $2; lsp[$1] = $4; next }
    if (!($1 in lsp)) next
    if (!lsp_header++) printf "\n%-13s %8s %10s\n", "event", "time", "rechecked"
    printf "%-13s %8s %10s\n", $1, ratio(lsp[$1], $4), rechecked[$1] " -> " $2
  }
  function ratio(old, new) { return old > 0 && new != "-" ? sprintf("%.2f", new / old) : "-" }
  BEGIN { printf "%-13s %8s %8s %8s\n", "case", "time", "memory", "c size" }
' "$previous" "$file"
