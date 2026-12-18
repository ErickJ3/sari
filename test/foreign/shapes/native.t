The native wrappers of an operation with a Text and a Bytes argument and a
Bytes result, of one with a Bytes argument and a Maybe Text result, and of a
trusted_pure binding with a Text and a Bytes argument, in a debug build. The C of a built program gives them the runtime, and native.c
calls them in place of its main.

  $ cat > hello.sari <<'SARI'
  > main : Console => List Text -> ()
  > main _ = Console.print "hi"
  > SARI
  $ sari build --debug --emit-c hello.sari -o hello
  $ grep -v '^int main(' hello.c > shapes_test.c
  $ cat native.c >> shapes_test.c
  $ cc -std=c11 -w -I../../native/owned.t shapes_test.c -o shapes_test
  $ ./shapes_test
  join ab c\0d: bytes "abc\x00d"
  join empty: bytes ""
  find e: Just text "\xc3\xa9"
  find empty: Just text ""
  find none: Nothing
  zeros: 2
  arguments kept: text "ab"
  blocks: 0

A buffer that is not valid UTF-8 aborts the run after freeing it. An adapter
that cannot allocate took no buffer, and the run aborts.

  $ ./shapes_test $(printf '\377')
  sari: a foreign function returned invalid UTF-8
  blocks: 0
  [2]
  $ ./shapes_test oom
  sari: out of memory
  [2]
