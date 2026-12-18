The examples, standard library, packages, benchmarks and conformance programs
stay formatted.

  $ cd ../..
  $ find examples std packages bench test/conformance -name '*.sari' |
  > while IFS= read -r source; do
  >   sari fmt --check "$source" || exit 1
  > done
