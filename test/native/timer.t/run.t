The real `Timer.elapsed` never goes back between two calls, in both backends.

  $ voxi run steady.voxi
  True True
  $ voxi build --debug steady.voxi -o steady
  $ ./steady
  True True

The real `Timer.sleep` returns at once for zero and a negative duration, and
waits at least as long as asked otherwise. A test never bounds how much
longer it waits: a loaded machine can wake it late.

  $ voxi run sleep.voxi
  True
  $ voxi build --debug sleep.voxi -o sleep
  $ ./sleep
  True
