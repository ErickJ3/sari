A tag test looks only at what tells the constructor apart from the others of
its type. A constructor without fields is an immediate: the test compares
the value with it. The only constructor with fields of its type is the only
cell: the test checks for a pointer. Only a type with several constructors
with fields reads the tag from the cell header, through `sr_tag`.

  $ sari build --emit-c tags.sari -o tags && ./tags
  2 6 0
  $ sed -n '/^static V g[0-9]*_tags_flip(V v[0-9]*) {/,/^}/p' tags.c | grep 'if ('
    if (v7 == SR_ENUM(0)) {
    if (v7 == SR_ENUM(1)) {
  $ sed -n '/^static int64_t g[0-9]*_tags_size(V v[0-9]*) {/,/^}/p' tags.c | grep 'if ('
    if (sr_is_ptr(v8)) {
    if (v8 == SR_ENUM(0)) {
  $ sed -n '/^static int64_t g[0-9]*_tags_area(V v[0-9]*) {/,/^}/p' tags.c | grep 'if ('
    if (sr_tag(v15) == 0) {
    if (sr_tag(v15) == 1) {
    if (v15 == SR_ENUM(2)) {
