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

A URL larger than 8,000,000 bytes gives the same refusal in both handlers.

  $ sari run long.sari
  malformed URL
  malformed URL
  $ sari build --emit-c long.sari -o long
  $ ./long
  malformed URL
  malformed URL
  $ nm -g long | grep sr_host_get
  [1]

The Sari handler catches bad limits first. A direct call to the adapter
must still return a fully initialized, disposable result for every URL.

  $ sed '/^int main(/d' long.c > limits.c
  $ cat >> limits.c <<'C'
  > #include <assert.h>
  > int main(void) {
  >   sr_in_text urls[] = {{"a", 1}, {"b", 1}};
  >   for (int limit = -1; limit <= 0; limit++) {
  >     sr_vector_http__outcome out = sr_host_get_all(limit, -1, (sr_in_texts){urls, 2});
  >     assert(out.len == 2 && !sr_vector_http__outcome_check(&out));
  >     for (size_t i = 0; i < out.len; i++)
  >       assert(out.data[i].tag == SR_HTTP__OUTCOME_REJECTED);
  >     sr_vector_http__outcome_dispose(&out);
  >   }
  > }
  > C
  $ cc -std=c11 -w limits.c -o limits -lm -pthread -lcurl
  $ ./limits
