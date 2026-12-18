`voxi run` and a native executable ignore SIGPIPE. A write to a closed pipe
fails with EPIPE, which `Stdout.write` and `Stderr.write` return as
`Err Closed`.

  $ (voxi run writer.voxi; echo "exit $?" >&2) | true
  stdout: closed
  exit 0
  $ { voxi run shouter.voxi 2>&1 >&3 | true; } 3>&1
  stderr: closed

`Console.print` cannot return the error, so the process dies of SIGPIPE, as
it would have without ignoring it, and the shell sees 141.

  $ (voxi run printer.voxi; echo "exit $?" >&2) | true
  exit 141
  $ voxi run printer.voxi | head -n 2
  line 0
  line 1

The native executable behaves the same.

  $ voxi build --debug writer.voxi -o writer
  $ voxi build --debug shouter.voxi -o shouter
  $ voxi build --debug printer.voxi -o printer
  $ (./writer; echo "exit $?" >&2) | true
  stdout: closed
  exit 0
  $ { ./shouter 2>&1 >&3 | true; } 3>&1
  stderr: closed
  $ (./printer; echo "exit $?" >&2) | true
  exit 141
  $ ./printer | head -n 2
  line 0
  line 1

The standard output reaches its file descriptor each time 65536 bytes have
filled the buffer, at `Stdout.flush` and when `main` returns. The standard
error is not buffered, so each mark below shows how many bytes of `a` had
reached the file before it.

  $ count () { tr '[]' '\n\n' | awk '/a/ { print length " bytes out" } !/a/ && NF'; }
  $ voxi run boundary.voxi 2>&1 | count
  wrote 65535
  65536 bytes out
  wrote 1
  65536 bytes out
  wrote 65537
  65536 bytes out
  wrote 65536
  1 bytes out
  flushed
  $ voxi build --debug boundary.voxi -o boundary
  $ ./boundary 2>&1 | count
  wrote 65535
  65536 bytes out
  wrote 1
  65536 bytes out
  wrote 65537
  65536 bytes out
  wrote 65536
  1 bytes out
  flushed
