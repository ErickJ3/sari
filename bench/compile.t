The generator of compile/run.sh writes a package that voxi checks, formats
as it is and runs, and a single file that does the same.

  $ sh compile/generate.sh gen 3 40
  $ (cd gen/package && voxi check . && voxi fmt --check . && voxi run main.voxi)
  129
  $ voxi check gen/single.voxi && voxi fmt --check gen/single.voxi && voxi run gen/single.voxi
  18

Module 3 uses Shared and its parent, module 1; main uses every module.

  $ grep '^use' gen/package/Lib/M3.voxi gen/package/main.voxi
  gen/package/Lib/M3.voxi:use Shared
  gen/package/Lib/M3.voxi:use Lib.M1 as Parent
  gen/package/main.voxi:use Lib.M1
  gen/package/main.voxi:use Lib.M2
  gen/package/main.voxi:use Lib.M3

With VOXI_TIMINGS set, voxi prints the wall time of each phase it ran on
standard error at exit, then the total and its peak heap. A check of the
package loads and types the whole package as one program.

  $ VOXI_TIMINGS=1 voxi check gen/package 2>&1 | sed -E 's/ [0-9.]+ / N /'
  timing loading N s 1 call
  timing typing N s 1 call
  timing total N s
  timing peak-heap N MiB
  $ VOXI_TIMINGS=1 voxi build gen/single.voxi -o single 2>&1 | sed -E 's/ [0-9.]+ / N /'
  timing loading N s 1 call
  timing typing N s 1 call
  timing lowering N s 1 call
  timing emission N s 1 call
  timing cc N s 1 call
  timing total N s
  timing peak-heap N MiB
  $ voxi build gen/single.voxi -o single 2>&1

The runner records the executable size and checksum outside the timed build.
It can still compare a build with a result that ends at c_bytes.

  $ mkdir bin out
  $ cat > bin/git <<'SH'
  > #!/bin/sh
  > case "$*" in
  >   *rev-parse*) echo bbbbbbb ;;
  >   *log*) printf 'bbbbbbb\naaaaaaa\n' ;;
  > esac
  > SH
  $ chmod +x bin/git
  $ cat > out/aaaaaaa.txt <<'EOF'
  > case seconds kib heap loading typing lowering emission cc loads c_bytes
  > build 1 20000 1 0.1 0.1 0.1 0.1 0.6 1 100000
  > EOF
  $ PATH=$PWD/bin:$PATH VOXI=$(command -v voxi) LSP_FRAME=../test/lsp/lsp_frame.exe \
  >   sh compile/run.sh --results out --modules 3 --lines 40 > ratios 2> log || cat log
  $ awk '$1 == "build" { print $1, NF }' ratios
  build 4
  $ awk '
  >   $1 == "case" { print $9, $11, $12, $13, $14 }
  >   $1 == "check" { print $1, $9, $11, $12, $13, $14 }
  >   $1 == "build" || $1 == "single-build" {
  >     if ($3 != "-" && $3 + 0 <= 0) print "invalid peak RSS"
  >     if ($9 + 0 <= 0 || $11 + 0 <= 0 || $13 + 0 <= 0) print "missing time or size"
  >     print $1, $12, $14
  >   }' out/bbbbbbb.txt
  cc c_bytes jobs exe_bytes checksum
  check - - - - -
  build 1 2275340276
  single-build 1 835504438
