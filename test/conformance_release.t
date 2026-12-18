The release native build, `sari build` without `--debug`, gives the same
results as the interpreter and the debug build: the same standard output,
standard error and exit status for every program. It runs apart from
conformance.t so that dune runs both at once.

  $ sh conformance/run.sh sh native.sh --release
  70 passed, 0 failed
