`voxi fmt` prints the canonical layout of a file. Comments stay with their
declaration or statement, and one blank line is kept wherever the source had
at least one.

  $ cat > messy.voxi <<'EOF'
  > -- Reports which links are alive.
  > use Net,Clock
  > 
  > 
  > type Status = Alive Int|Dead Text -- what a check finds
  > count : List Status -> Int
  > count statuses = statuses|>List.filter alive|>List.length
  > main urls =
  >   -- every url is checked
  >   reports = urls |> List.map check
  >   if count reports > 0 then Console.print "{count reports} alive" else Console.print "\{none}"
  >   -- done
  > EOF
  $ voxi fmt messy.voxi > formatted.voxi
  $ cat formatted.voxi
  -- Reports which links are alive.
  use Net, Clock
  
  type Status
    = Alive Int
    | Dead Text  -- what a check finds
  count : List Status -> Int
  count statuses = statuses
    |> List.filter alive
    |> List.length
  main urls =
    -- every url is checked
    reports = urls |> List.map check
    if count reports > 0 then Console.print "{count reports} alive"
    else Console.print "\{none}"
    -- done

Formatting is idempotent, and `--check` passes on formatted files silently.

  $ voxi fmt formatted.voxi | diff formatted.voxi -
  $ voxi fmt --check formatted.voxi

`--check` fails on a file that is not formatted.

  $ voxi fmt --check messy.voxi
  messy.voxi: not formatted, run voxi fmt --write
  [1]

A file with errors is refused and nothing is printed on stdout.

  $ cat > broken.voxi <<'EOF'
  > f x = x == 1 == 2
  > g = 1
  > EOF
  $ voxi fmt broken.voxi
  broken.voxi:1:14: comparisons do not chain
  [1]
