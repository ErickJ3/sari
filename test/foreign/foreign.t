The embedded fixture has no privileges when checked from disk, including
through a link under the directory used in compiler diagnostics.

  $ sari check Host.sari
  Host.sari:1:1: foreign declarations are only allowed in the bundled standard library
  Host.sari:3:1: foreign declarations are only allowed in the bundled standard library
  [1]
  $ mkdir -p '<std>/host' && ln -s ../../Host.sari '<std>/host/Host.sari'
  $ sari check '<std>/host/Host.sari'
  <std>/host/Host.sari:1:1: foreign declarations are only allowed in the bundled standard library
  <std>/host/Host.sari:3:1: foreign declarations are only allowed in the bundled standard library
  [1]

Both words are ordinary names, even at the start of an equation.

  $ cat > names.sari <<'SARI'
  > foreign : Int -> Int -> Int
  > foreign trusted_pure x = trusted_pure + x
  > trusted_pure : Int
  > trusted_pure = foreign 3 4
  > test "ordinary names" = trusted_pure == 7
  > SARI
  $ sari test names.sari
  ok ordinary names
  1 passed, 0 failed

Formatting preserves the binding and the comment on each operation.

  $ cat > messy.sari <<'SARI'
  > foreign   trusted_pure sqrt:Float->Float="sqrt"
  > foreign capability  FileIO
  >    read:Text ->Bytes="sr_host_read" -- data
  >    write:Text-> Bytes->()="sr_host_write"
  > SARI
  $ sari fmt messy.sari > formatted.sari && cat formatted.sari
  foreign trusted_pure sqrt : Float -> Float = "sqrt"
  foreign capability FileIO
    read : Text -> Bytes = "sr_host_read"  -- data
    write : Text -> Bytes -> () = "sr_host_write"
  $ sari fmt --check formatted.sari
  $ sari parse messy.sari > before && sari parse formatted.sari | diff before -
