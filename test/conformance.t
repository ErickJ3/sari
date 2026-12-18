Every program of the conformance suite prints its expected output and errors
and exits with its expected status. Another backend runs the same suite with
`sh conformance/run.sh SARI`, where `SARI run FILE ARGS` and `SARI test FILE`
behave like `sari`.

  $ sh conformance/run.sh sari
  68 passed, 0 failed

The native backend gives the same results. `native.sh` runs each program
with `sari build --debug` and its executable, which also fails when a value
is still alive when `main` returns.

  $ sh conformance/run.sh sh native.sh
  68 passed, 0 failed
