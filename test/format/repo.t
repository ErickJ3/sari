The examples, standard library, packages, benchmarks and conformance programs
stay formatted.

  $ cd ../..
  $ find examples std packages bench test/conformance -name '*.voxi' |
  > while IFS= read -r source; do
  >   voxi fmt --check "$source" || exit 1
  > done
