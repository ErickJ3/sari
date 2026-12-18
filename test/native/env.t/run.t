The real `Env.get` tells a variable set to a value, set to the empty text and
unset apart, in both backends. A name with `=` is Nothing even when an entry
of the environment starts with it, and a value that is not UTF-8 is Nothing.

  $ export VOXI_SET='é€😀 x' VOXI_EMPTY= VOXI_EQ='B=x' VOXI_BAD=$(printf 'a\377')
  $ voxi build --debug lookup.voxi -o lookup
  $ env -u VOXI_UNSET voxi run lookup.voxi VOXI_SET VOXI_EMPTY VOXI_UNSET VOXI_EQ=B VOXI_BAD
  VOXI_SET: Just "é€😀 x"
  VOXI_EMPTY: Just ""
  VOXI_UNSET: Nothing
  VOXI_EQ=B: Nothing
  VOXI_BAD: Nothing
  $ env -u VOXI_UNSET ./lookup VOXI_SET VOXI_EMPTY VOXI_UNSET VOXI_EQ=B VOXI_BAD
  VOXI_SET: Just "é€😀 x"
  VOXI_EMPTY: Just ""
  VOXI_UNSET: Nothing
  VOXI_EQ=B: Nothing
  VOXI_BAD: Nothing
