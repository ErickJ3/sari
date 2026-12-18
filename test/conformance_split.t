The native backend gives the same results with each program split into C
units (--jobs 4): a debug build with the same reference counts as one
built as one unit, and a release build.

  $ RC_STATS=$PWD/one sh conformance/run.sh sh native.sh
  69 passed, 0 failed
  $ RC_STATS=$PWD/four sh conformance/run.sh sh native.sh --jobs 4
  69 passed, 0 failed
  $ cmp one four && wc -l < one | tr -d ' '
  60
  $ sh conformance/run.sh sh native.sh --release --jobs 4
  69 passed, 0 failed
