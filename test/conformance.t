Every program of the conformance suite prints its expected output and errors
and exits with its expected status. Another backend runs the same suite with
`sh conformance/run.sh VOXI`, where `VOXI run FILE ARGS` and `VOXI test FILE`
behave like `voxi`.

  $ sh conformance/run.sh voxi
  24 passed, 0 failed
