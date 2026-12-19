The native wrappers of an operation with a Text and a Bytes argument and a
Bytes result, of one with a Bytes argument and a Maybe Text result, and of a
trusted_pure binding with a Text and a Bytes argument, in a debug build. The C of a built program gives them the runtime, and native.c
calls them in place of its main.

  $ cat > hello.sari <<'SARI'
  > main : Console => List Text -> ()
  > main _ = Console.print "hi"
  > SARI
  $ sari build --debug --emit-c hello.sari -o hello
  $ sed '/^int main(/d; s/void \*p = malloc(size);/void *p = sr_pending_result \&\& tag == SR_TEXT \&\& size == sizeof(sr_text) + 9 \&\& getenv("FAIL_ECHO") ? NULL : malloc(size);/' hello.c > shapes_test.c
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

A Result of Text or of a private sum, Outcome, whose cases hold nothing, an
Int, a Text and a Bytes. The adapter returns a struct with a field for each
case; the wrapper converts the case its tag names and frees every buffer in
the struct.

  $ ./shapes_test fetch ok gone code note blob
  fetch ok: Ok "fine"
  fetch gone: Err Gone
  fetch code: Err Code -9223372036854775808
  fetch note: Err Note text "why"
  fetch blob: Err Blob bytes "a\xff"
  blocks: 0

Text that is not valid UTF-8, in the Ok or in a case, and a tag that is not
one of the result's or of the sum's, are defects: the run aborts after
freeing every buffer, including those of the cases the tag does not name.
A buffer that could not be allocated aborts as any allocation failure does.

  $ ./shapes_test fetch bad
  sari: a foreign function returned invalid UTF-8
  blocks: 0
  [2]
  $ ./shapes_test fetch badnote
  sari: a foreign function returned invalid UTF-8
  blocks: 0
  [2]
  $ ./shapes_test fetch tag
  sari: a foreign function returned an invalid tag
  blocks: 0
  [2]
  $ ./shapes_test fetch case
  sari: a foreign function returned an invalid tag
  blocks: 0
  [2]
  $ ./shapes_test fetch oom
  sari: out of memory
  [2]

A thousand tuples with two owned fields and vectors with three views into
one allocation leave no buffers behind. A long vector keeps its order.
Invalid text, missing storage, an invalid result tag and an overflowing
count all abort after disposal.

  $ ./shapes_test flat 0
  blocks: 0
  $ ./shapes_test flat 1
  sari: a foreign function returned invalid UTF-8
  blocks: 0
  [2]
  $ ./shapes_test flat 2
  sari: out of memory
  blocks: 0
  [2]
  $ ./shapes_test flat 3
  sari: a foreign function returned an invalid tag
  blocks: 0
  [2]
  $ ./shapes_test flat 4
  sari: out of memory
  blocks: 0
  [2]
  $ ./shapes_test flat 5
  sari: a foreign function returned invalid UTF-8
  blocks: 0
  [2]
  $ ./shapes_test flat 6
  sari: out of memory
  blocks: 0
  [2]

A borrowed text vector and every owned field in the returned cases are
released after 1,000 batches and after a bad middle element.

  $ ./shapes_test batch 0
  blocks: 0
  $ ./shapes_test batch 1
  sari: a foreign function returned an invalid tag
  blocks: 0
  [2]
  $ ./shapes_test batch 2
  sari: out of memory
  blocks: 0
  [2]

The command never starts a child. Both endings, empty and large input,
an empty directory and an error release all input views and output buffers.
A nested invalid string, bad ending tag and failed allocations do too.

  $ for key in 0 1 2 6 7 8; do ./shapes_test command $key; done
  blocks: 0
  blocks: 0
  blocks: 0
  blocks: 0
  blocks: 0
  blocks: 0
  $ ./shapes_test command 3
  sari: a foreign function returned invalid UTF-8
  blocks: 0
  [2]
  $ ./shapes_test command 4
  sari: a foreign function returned an invalid tag
  blocks: 0
  [2]
  $ FAIL_ECHO=1 ./shapes_test command 2
  sari: out of memory
  blocks: 0
  [2]
  $ for size in 64 3 4 5 8; do FAIL_SIZE=$size ./shapes_test command 2 || echo $?; done
  sari: out of memory
  blocks: 0
  2
  sari: out of memory
  blocks: 0
  2
  sari: out of memory
  blocks: 0
  2
  sari: out of memory
  blocks: 0
  2
  sari: out of memory
  blocks: 0
  2
