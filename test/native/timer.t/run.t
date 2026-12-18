The real `Timer.elapsed` never goes back between two calls, in both backends.

  $ sari run steady.sari
  True True
  $ sari build --debug steady.sari -o steady
  $ ./steady
  True True

The real `Timer.sleep` returns at once for zero and a negative duration, and
waits at least as long as asked otherwise. A test never bounds how much
longer it waits: a loaded machine can wake it late.

  $ sari run sleep.sari
  True
  $ sari build --debug sleep.sari -o sleep
  $ ./sleep
  True
