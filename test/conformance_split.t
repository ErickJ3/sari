The native backend gives the same results with each program split into C
units (VOXI_UNITS=4): a debug build with the same reference counts as one
built as one unit, and a release build.

  $ RC_STATS=$PWD/one sh conformance/run.sh sh native.sh
  68 passed, 0 failed
  $ VOXI_UNITS=4 RC_STATS=$PWD/four sh conformance/run.sh sh native.sh
  68 passed, 0 failed
  $ cmp one four && wc -l < one | tr -d ' '
  59
  $ VOXI_UNITS=4 sh conformance/run.sh sh native.sh --release
  68 passed, 0 failed
