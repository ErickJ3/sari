The real `Env.get` tells a variable set to a value, set to the empty text and
unset apart, in both backends. A name with `=` is Nothing even when an entry
of the environment starts with it, and a value that is not UTF-8 is Nothing.

  $ export SARI_SET='é€😀 x' SARI_EMPTY= SARI_EQ='B=x' SARI_BAD=$(printf 'a\377')
  $ sari build --debug lookup.sari -o lookup
  $ env -u SARI_UNSET sari run lookup.sari SARI_SET SARI_EMPTY SARI_UNSET SARI_EQ=B SARI_BAD
  SARI_SET: Just "é€😀 x"
  SARI_EMPTY: Just ""
  SARI_UNSET: Nothing
  SARI_EQ=B: Nothing
  SARI_BAD: Nothing
  $ env -u SARI_UNSET ./lookup SARI_SET SARI_EMPTY SARI_UNSET SARI_EQ=B SARI_BAD
  SARI_SET: Just "é€😀 x"
  SARI_EMPTY: Just ""
  SARI_UNSET: Nothing
  SARI_EQ=B: Nothing
  SARI_BAD: Nothing
