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

No program can name the private capability of a provider, the provider
module or an entry: a file on its own and a package module get the ordinary
errors for names that do not exist.

  $ cat > raw.sari <<'SARI'
  > main : TimeIO, Console => List Text -> ()
  > main _ = Console.print "{TimeIO.wall_ms ()}"
  > SARI
  $ sari check raw.sari
  raw.sari:1:8: unknown capability or class TimeIO
  raw.sari:2:26: unknown name TimeIO.wall_ms
  [1]
  $ cat > entry.sari <<'SARI'
  > use Time
  > 
  > main : Console => List Text -> ()
  > main _ =
  >   with Clock.clock ()
  >   Console.print "{(Clock.now ()).millis}"
  > SARI
  $ sari check entry.sari
  entry.sari:1:5: unknown module Time
  entry.sari:5:8: unknown name Clock.clock
  [1]
  $ cat > angle.sari <<'SARI'
  > main : Console => List Text -> ()
  > main _ = Console.print "{<host>.Time.timer ()}"
  > SARI
  $ sari check angle.sari
  angle.sari:2:26: expected an expression, found '<'
  [1]
  $ mkdir App && echo 'package App' > App/sari.pkg
  $ cp raw.sari App/main.sari && cp entry.sari App/Entry.sari
  $ sari check App
  App/Entry.sari:1:5: unknown module Time
  App/Entry.sari:5:8: unknown name Clock.clock
  App/main.sari:1:8: unknown capability or class TimeIO
  App/main.sari:2:26: unknown name TimeIO.wall_ms
  [1]
