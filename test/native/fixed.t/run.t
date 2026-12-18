Float.fixed uses a decimal point and leaves the caller's numeric locale
alone. Skip the check if no installed locale uses a comma.

  $ cc -std=c11 -I../../../runtime fixed.c -o fixed
  $ locale -a | ./fixed
