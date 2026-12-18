`examples/copy.sari` copies a file through `Blobs.fold` and `Blobs.replace`
and prints the sum of its chunk lengths. A fixture with a NUL, invalid UTF-8
and more than one chunk comes out byte for byte in both backends, and the sum
is the file's size.

  $ { printf 'a\000b\377c'; head -c 10000 /dev/zero; printf '\300\200'; } > fixture.bin
  $ wc -c < fixture.bin | tr -d ' '
  10007
  $ sari build --debug ../../examples/copy.sari -o copy
  $ sari run ../../examples/copy.sari fixture.bin interpreted.bin
  10007
  $ ./copy fixture.bin native.bin
  10007
  $ cmp fixture.bin interpreted.bin && cmp fixture.bin native.bin && echo same
  same

A new file gets 0666 less the umask. A file that is replaced keeps its
permissions.

  $ umask 022
  $ ./copy fixture.bin fresh.bin
  10007
  $ ls -l fresh.bin | cut -c1-10
  -rw-r--r--
  $ chmod 640 native.bin
  $ printf 'new' > small.bin
  $ sari run ../../examples/copy.sari small.bin native.bin
  3
  $ ./copy small.bin interpreted.bin
  3
  $ chmod 604 interpreted.bin
  $ ./copy fixture.bin interpreted.bin
  10007
  $ ls -l native.bin interpreted.bin | cut -c1-10
  -rw----r--
  -rw-r-----

The mode is set after the bytes are written, since a write by an owner
other than root clears setuid, so a setuid file stays setuid.

  $ for copy in "sari run ../../examples/copy.sari" ./copy; do
  >   printf 'old' > setuid.bin && chmod 4755 setuid.bin
  >   $copy small.bin setuid.bin && ls -l setuid.bin | cut -c1-10 && cat setuid.bin && echo
  > done
  3
  -rwsr-xr-x
  new
  3
  -rwsr-xr-x
  new

A failure leaves the original as it was and no hidden file behind, in both
backends: a directory that cannot be written, and a write over the file size
limit (`ulimit -f`, with SIGXFSZ ignored), where the first write stops short
at 512 bytes and the next fails with EFBIG.

  $ mkdir locked && printf 'old' > locked/target.bin && chmod 555 locked
  $ for copy in "sari run ../../examples/copy.sari" ./copy; do
  >   $copy fixture.bin locked/target.bin || echo "exit $?"
  >   cat locked/target.bin && echo && ls -A locked
  > done
  copy: cannot write locked/target.bin: denied
  exit 1
  old
  target.bin
  copy: cannot write locked/target.bin: denied
  exit 1
  old
  target.bin
  $ chmod 755 locked
  $ for copy in "sari run ../../examples/copy.sari" ./copy; do
  >   (ulimit -f 1; trap '' XFSZ; $copy fixture.bin small.bin) || echo "exit $?"
  >   cat small.bin && echo && ls -A | grep '^\.' || echo no hidden file
  > done
  copy: cannot write small.bin: File too large
  exit 1
  new
  no hidden file
  copy: cannot write small.bin: File too large
  exit 1
  new
  no hidden file

A missing source is reported and nothing is written.

  $ ./copy missing.bin out.bin
  copy: cannot read missing.bin: missing
  [1]
  $ test -e out.bin || echo absent
  absent

Each fold closes its file however it ends, so 200 early stops and 200
failures on a directory, under a limit of 12 descriptors, leave the program
able to open another file.

  $ sari build --debug stops.sari -o stops
  $ (ulimit -n 12; sari run stops.sari)
  200 early stops
  then read 754 bytes
  $ (ulimit -n 12; ./stops)
  200 early stops
  then read 754 bytes
