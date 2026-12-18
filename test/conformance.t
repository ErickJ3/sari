Every program of the conformance suite prints its expected output and errors
and exits with its expected status. Another backend runs the same suite with
`sh conformance/run.sh VOXI`, where `VOXI run FILE ARGS` and `VOXI test FILE`
behave like `voxi`.

  $ sh conformance/run.sh voxi
  34 passed, 0 failed

The native backend gives the same results. `native.sh` runs each program
with `voxi build --debug` and its executable, which also fails when a value
is still alive when `main` returns.

  $ sh conformance/run.sh sh native.sh
  34 passed, 0 failed
