`examples/check.voxi` runs a program with its arguments and no shell
between, under a deadline that CHECK_TIMEOUT_MS sets, prints what it
printed and exits with its status. The helper beside it prints each
argument in brackets, so spaces and shell punctuation arrive literally.

  $ helper=../../examples/check-helper.sh
  $ voxi build --debug ../../examples/check.voxi -o check
  $ voxi run ../../examples/check.voxi $helper "a b" "'q'" '"d"' ';' '$HOME' '*' '|' '\' '`x`' ''
  [a b]
  ['q']
  ["d"]
  [;]
  [$HOME]
  [*]
  [|]
  [\]
  [`x`]
  []
  $ ./check $helper "a b" "'q'" '"d"' ';' '$HOME' '*' '|' '\' '`x`' ''
  [a b]
  ['q']
  ["d"]
  [;]
  [$HOME]
  [*]
  [|]
  [\]
  [`x`]
  []

The helper's exit status passes through.

  $ voxi run ../../examples/check.voxi $helper exit 7
  [exit]
  [7]
  [7]
  $ ./check $helper exit 7
  [exit]
  [7]
  [7]

A missing program exits 127, one that may not be run 126, and a usage error
or a malformed CHECK_TIMEOUT_MS 125.

  $ voxi run ../../examples/check.voxi ./no-such-helper
  check: ./no-such-helper: missing
  [127]
  $ ./check ./no-such-helper
  check: ./no-such-helper: missing
  [127]
  $ voxi run ../../examples/check.voxi ../../examples/check.voxi
  check: ../../examples/check.voxi: denied
  [126]
  $ ./check ../../examples/check.voxi
  check: ../../examples/check.voxi: denied
  [126]
  $ voxi run ../../examples/check.voxi
  usage: check PROGRAM [ARGUMENT...]
  [125]
  $ ./check
  usage: check PROGRAM [ARGUMENT...]
  [125]
  $ CHECK_TIMEOUT_MS=soon voxi run ../../examples/check.voxi $helper
  check: CHECK_TIMEOUT_MS is not an integer
  [125]
  $ CHECK_TIMEOUT_MS=soon ./check $helper
  check: CHECK_TIMEOUT_MS is not an integer
  [125]

A helper killed by a signal exits 128 plus its number.

  $ voxi run ../../examples/check.voxi $helper signal 15
  [signal]
  [15]
  [143]
  $ ./check $helper signal 15
  [signal]
  [15]
  [143]

Output that is not UTF-8 is printed up to its first invalid byte.

  $ voxi run ../../examples/check.voxi $helper binary
  [binary]
  ok
  check: stdout is not UTF-8 from byte 12, 2 bytes left out
  $ ./check $helper binary
  [binary]
  ok
  check: stdout is not UTF-8 from byte 12, 2 bytes left out

A helper past the deadline exits 124, and the helper is gone afterwards:
ps finds no process with its pid, not even a zombie.

  $ CHECK_TIMEOUT_MS=300 voxi run ../../examples/check.voxi $helper sleep 10 2>err
  [sleep]
  [10]
  [124]
  $ sed 1d err
  check: timed out
  $ ps -o stat= -p $(head -n 1 err)
  [1]
  $ CHECK_TIMEOUT_MS=300 ./check $helper sleep 10 2>err
  [sleep]
  [10]
  [124]
  $ ps -o stat= -p $(head -n 1 err)
  [1]
