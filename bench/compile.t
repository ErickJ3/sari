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
