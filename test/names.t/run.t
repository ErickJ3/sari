A name that is not valid UTF-8 cannot be a Text, so Dirs.entries and
Dirs.current fail on one with Failed and the name, each byte outside
printable ASCII written \xHH and a backslash doubled. Of several such names,
entries reports the first in byte order. File systems on macOS refuse these
names, so this test runs on Linux only.

  $ voxi build --debug names.voxi -o names
  $ mkdir odd && cd odd
  $ printf x > ok.txt
  $ printf x > "$(printf 'z\376')"
  $ printf x > "$(printf 'bad\377\\name')"
  $ voxi run ../names.voxi
  entries: Failed name is not valid UTF-8: bad\xff\\name
  current: Ok
  $ ../names
  entries: Failed name is not valid UTF-8: bad\xff\\name
  current: Ok

The working directory is reported the same way, as its whole path.

  $ mkdir "$(printf 'dir\377')" && cd "$(printf 'dir\377')"
  $ voxi run ../../names.voxi | sed 's|: /.*/|: .../|'
  entries: Ok
  current: Failed name is not valid UTF-8: .../dir\xff
  $ ../../names | sed 's|: /.*/|: .../|'
  entries: Ok
  current: Failed name is not valid UTF-8: .../dir\xff
