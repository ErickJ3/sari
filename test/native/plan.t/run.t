The context of main selects the real handlers. A local handler supplies
the same operations without the C adapter. Check both build modes against
the interpreter, including a link of every split unit at -O0. The Net-only and
Stdin-only programs check the result through their exit status. The last
two reach Process through List.map and Net through a wrapping handler.

  $ sh check.sh
  offline
  unsupported scheme
  0
  both
  started
  wrapped unsupported scheme

  $ sari build --jobs 1 --emit-c both.sari -o explicit
  $ sari build --emit-c both.sari -o default
  $ cmp explicit.c default.c
