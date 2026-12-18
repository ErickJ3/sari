`sari run` and a native executable ignore SIGPIPE. A write to a closed pipe
fails with EPIPE, which `Stdout.write` and `Stderr.write` return as
`Err Closed`.

  $ (sari run writer.sari; echo "exit $?" >&2) | true
  stdout: closed
  exit 0
  $ { sari run shouter.sari 2>&1 >&3 | true; } 3>&1
  stderr: closed

`Console.print` cannot return the error, so the process dies of SIGPIPE, as
it would have without ignoring it, and the shell sees 141.

  $ (sari run printer.sari; echo "exit $?" >&2) | true
  exit 141
  $ sari run printer.sari | head -n 2
  line 0
  line 1

The native executable behaves the same.

  $ sari build --debug writer.sari -o writer
  $ sari build --debug shouter.sari -o shouter
  $ sari build --debug printer.sari -o printer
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
  $ sari run boundary.sari 2>&1 | count
  wrote 65535
  65536 bytes out
  wrote 1
  65536 bytes out
  wrote 65537
  65536 bytes out
  wrote 65536
  1 bytes out
  flushed
  $ sari build --debug boundary.sari -o boundary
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
