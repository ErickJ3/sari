The runner names the results file after the commit and compares it with the
results of the most recent earlier commit. A stand-in git gives it a history
of two commits.

  $ mkdir bin
  $ cat > bin/git <<'SH'
  > #!/bin/sh
  > case "$*" in
  >   *rev-parse*) echo bbbbbbb ;;
  >   *log*) printf 'bbbbbbb\naaaaaaa\n' ;;
  > esac
  > SH
  $ chmod +x bin/git
  $ export PATH=$PWD/bin:$PATH VOXI=$(command -v voxi)

With no earlier results there is nothing to compare.

  $ sh run.sh --results out --test-size nqueens 2>/dev/null
  No earlier commit has results to compare with.
  $ ls out
  bbbbbbb.txt
  $ head -n 1 out/bbbbbbb.txt
  commit   bbbbbbb
  $ awk '$1 == "nqueens" { print $1, $2, $3 }' out/bbbbbbb.txt
  nqueens native 8
  nqueens interp 8
  nqueens c 8
  nqueens 8 4117
  $ tail -n 1 out/bbbbbbb.txt
  nqueens              8         4117            0         2048         6165

Against results where every run took 100 seconds and 1000000000 KiB, every
ratio rounds to zero.

  $ awk '$2 ~ /^(native|interp|c)$/ { $4 = 100; $5 = 1000000000 } { print }' out/bbbbbbb.txt > out/aaaaaaa.txt
  $ sh run.sh --results out --test-size nqueens 2>/dev/null
  Ratios to aaaaaaa, new over old: below 1 is faster or smaller.
  
  benchmark    impl        time   memory
  nqueens      native      0.00     0.00
  nqueens      interp      0.00     0.00
  nqueens      c           0.00     0.00

With `--no-interp` the file has no interp rows, and the comparison with a file
that has them lists only the rows both have.

  $ sh run.sh --results out --test-size --no-interp nqueens 2>/dev/null
  Ratios to aaaaaaa, new over old: below 1 is faster or smaller.
  
  benchmark    impl        time   memory
  nqueens      native      0.00     0.00
  nqueens      c           0.00     0.00
  $ awk '$1 == "nqueens" { print $2 }' out/bbbbbbb.txt
  native
  c
  8
