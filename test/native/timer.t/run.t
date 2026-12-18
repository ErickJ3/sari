The real `Timer.elapsed` never goes back between two calls, in both backends.

  $ voxi run steady.voxi
  True True
  $ voxi build --debug steady.voxi -o steady
  $ ./steady
  True True
