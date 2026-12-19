Float.fixed returns text that its C adapter allocates; the wrapper copies it
into a Text and frees the buffer. count.h counts the blocks still taken from
malloc at exit: a thousand calls leave as many as one call does.

  $ CC="cc -include $PWD/count.h" sari build owned.sari -o counted
  $ ./counted 1
  5
  blocks: 4
  $ ./counted 1000
  6893
  blocks: 4

An adapter that cannot allocate its result aborts the run like any other
allocation failure. 1000.000 takes 8 bytes.

  $ FAIL_SIZE=8 ./counted 1000
  sari: out of memory
  blocks: 4
  [2]

The Text values themselves are all dropped: one call or a thousand leave the
same 3 cells live.

  $ sari build --debug owned.sari -o debug
  $ SARI_RC_STATS=1 ./debug 1
  5
  sari: 7 allocated, 1 reused, 0 dups, 4 drops
  $ SARI_RC_STATS=1 ./debug 1000
  6893
  sari: 1006 allocated, 1 reused, 0 dups, 1003 drops

Env.get borrows the name and returns the value in a buffer that its C
adapter allocates, or no buffer when the variable is unset. Every path
frees what it takes: a thousand lookups of a set, an empty, an unset and a
non-UTF-8 variable, a name with = and a name with a zero byte leave as many
blocks as one lookup does.

  $ export SARI_SET=abc SARI_EMPTY= SARI_BAD=$(printf 'a\377')
  $ CC="cc -include $PWD/count.h" sari build env.sari -o env
  $ env -u SARI_UNSET ./env 1 SARI_SET SARI_EMPTY SARI_UNSET SARI_BAD SARI_SET=x
  SARI_SET: 4
  SARI_EMPTY: 1
  SARI_UNSET: 0
  SARI_BAD: 0
  SARI_SET=x: 0
  zero byte: 0
  blocks: 10
  $ env -u SARI_UNSET ./env 1000 SARI_SET SARI_EMPTY SARI_UNSET SARI_BAD SARI_SET=x
  SARI_SET: 4000
  SARI_EMPTY: 1000
  SARI_UNSET: 0
  SARI_BAD: 0
  SARI_SET=x: 0
  zero byte: 0
  blocks: 10

The adapter cannot copy the name (SARI_SET and its zero byte take 9 bytes),
the value abc (3 bytes) or the empty value (1 byte): the run aborts like any
other allocation failure.

  $ FAIL_SIZE=9 ./env 1 SARI_SET
  sari: out of memory
  blocks: 5
  [2]
  $ FAIL_SIZE=3 ./env 1 SARI_SET
  sari: out of memory
  blocks: 5
  [2]
  $ FAIL_SIZE=1 ./env 1 SARI_EMPTY
  sari: out of memory
  blocks: 5
  [2]

The interpreter gives the same sizes.

  $ env -u SARI_UNSET sari run env.sari 1000 SARI_SET SARI_EMPTY SARI_UNSET SARI_BAD SARI_SET=x
  SARI_SET: 4000
  SARI_EMPTY: 1000
  SARI_UNSET: 0
  SARI_BAD: 0
  SARI_SET=x: 0
  zero byte: 0

Files.read and Files.write copy the path into a C string, and the adapter
returns the file in a buffer, or a failure with a copied errno message,
inside a Result. A thousand reads and writes of a file, a file that is not
UTF-8, a missing file, a directory and a file without permissions leave as
many blocks as one of each does. Writing PATH/out fails with Not a
directory for a file and succeeds in the directory.

  $ printf 'abcd' > text.txt && printf 'a\377' > bad.txt && mkdir folder
  $ printf 's' > locked.txt && chmod 000 locked.txt
  $ CC="cc -include $PWD/count.h" sari build files.sari -o files
  $ ./files 1 text.txt bad.txt missing.txt folder locked.txt
  text.txt: 19
  bad.txt: 30
  missing.txt: 14
  folder: 15
  locked.txt: 21
  blocks: 9
  $ ./files 1000 text.txt bad.txt missing.txt folder locked.txt
  text.txt: 19000
  bad.txt: 30000
  missing.txt: 14000
  folder: 15000
  locked.txt: 21000
  blocks: 9

The adapter cannot copy the path text.txt (9 bytes) or text.txt/out (13
bytes), the contents abcd (a buffer of 5 bytes) or the message Not a
directory (15 bytes): the run aborts like any other allocation failure.

  $ FAIL_SIZE=9 ./files 1 text.txt
  sari: out of memory
  blocks: 5
  [2]
  $ FAIL_SIZE=13 ./files 1 text.txt
  sari: out of memory
  blocks: 7
  [2]
  $ FAIL_SIZE=5 ./files 1 text.txt
  sari: out of memory
  blocks: 5
  [2]
  $ FAIL_SIZE=15 ./files 1 text.txt
  sari: out of memory
  blocks: 7
  [2]

The interpreter gives the same sizes.

  $ sari run files.sari 1000 text.txt bad.txt missing.txt folder locked.txt
  text.txt: 19000
  bad.txt: 30000
  missing.txt: 14000
  folder: 15000
  locked.txt: 21000

Only a program whose main names Files carries the file read adapter.

  $ sari build --emit-c files.sari -o files > /dev/null
  $ grep -c 'sr_files__failure;\|sr_host_read_file(sr_in_text' files.c
  3
  $ sari build --emit-c env.sari -o env > /dev/null
  $ grep -c 'sr_files__failure\|sr_host_read_file' env.c
  0
  [1]

A directory large enough to grow the vector. The adapter copies all names
into one block. The wrapper releases that block even if it cannot allocate
the first Bytes value. A Files-only build omits the directory adapter and
a Dirs-only build omits file reads.

  $ mkdir large
  $ for i in $(seq 100 199); do touch large/$i; done
  $ CC="cc -include $PWD/count.h" sari build --emit-c dirs.sari -o dirs
  $ grep -c 'sr_host_entries' files.c
  0
  [1]
  $ grep -c 'sr_host_read_file' dirs.c
  0
  [1]
  $ ./dirs 1 large
  100
  blocks: 102
  $ ./dirs 1000 large
  100000
  blocks: 102
  $ sari run dirs.sari 1000 large
  100000
  $ FAIL_SIZE=6 ./dirs 1 large
  sari: out of memory
  blocks: 4
  [2]
  $ FAIL_SIZE=1024 ./dirs 1 large
  sari: out of memory
  blocks: 4
  [2]
  $ FAIL_GROW=1 ./dirs 1 large
  sari: out of memory
  blocks: 4
  [2]
  $ FAIL_SIZE=28 ./dirs 1 large
  sari: out of memory
  blocks: 4
  [2]

Both backends return Failed "Input/output error" after ten entries and discard
the partial vector. A thousand calls can still open the directory.

  $ CC="cc -include $PWD/count.h -include $PWD/partial.h" sari build dirs.sari -o partial
  $ ../../interp/partial/partial.exe
  -1
  $ ./partial 1 large
  -1
  blocks: 4
  $ ./partial 1000 large
  -1000
  blocks: 4

Process.run copies the program, the arguments and the environment into C
strings and returns each captured stream in a buffer, or a failure with a
copied message. A thousand runs of each path leave as many blocks as one
run does: captured streams, an Only environment, a missing program, a
negative limit, a missing directory, a file as directory, a stream past the
limit, a passed deadline and a stream that grows its buffer. An empty
environment keeps the sizes of the copies the same on every machine.

  $ CC="cc -include $PWD/count.h" sari build process.sari -o process
  $ env -i ./process 1
  captured: 8
  only: 9
  missing: 0
  negative limit: 28
  no directory: 0
  file as directory: 15
  truncated: 10
  deadline: 0
  large: 100000
  blocks: 23
  $ env -i ./process 1000
  captured: 8000
  only: 9000
  missing: 0
  negative limit: 28000
  no directory: 0
  file as directory: 15000
  truncated: 10000
  deadline: 0
  large: 100000000
  blocks: 23

The runner cannot copy the message Not a directory (15 bytes) or grow the
buffer of a stream: the child is killed and reaped and the run aborts like
any other allocation failure.

  $ env -i FAIL_SIZE=15 ./process 1
  captured: 8
  only: 9
  missing: 0
  negative limit: 28
  no directory: 0
  sari: out of memory
  blocks: 23
  [2]
  $ env -i FAIL_GROW=1 ./process 1
  captured: 8
  only: 9
  missing: 0
  negative limit: 28
  no directory: 0
  file as directory: 15
  truncated: 10
  deadline: 0
  sari: out of memory
  blocks: 24
  [2]

The interpreter gives the same sizes.

  $ env -i "$(command -v sari)" run process.sari 1000
  captured: 8000
  only: 9000
  missing: 0
  negative limit: 28000
  no directory: 0
  file as directory: 15000
  truncated: 10000
  deadline: 0
  large: 100000000
