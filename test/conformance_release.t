The release native build, `voxi build` without `--debug`, gives the same
results as the interpreter and the debug build: the same standard output,
standard error and exit status for every program. It runs apart from
conformance.t so that dune runs both at once.

  $ sh conformance/run.sh sh native.sh --release
  67 passed, 0 failed
