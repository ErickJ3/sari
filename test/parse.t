`voxi parse` prints the tree of a file.

  $ cat > hello.voxi <<'EOF'
  > greet : Console => Text -> ()
  > greet name = Console.print "hello {name}\n"
  > test "greeting" = greet "x" == ()
  > EOF
  $ voxi parse hello.voxi
  (file
    (signature greet (context Console) (-> Text ()))
    (= (greet name) (Console.print (text "hello " name "\n")))
    (test "greeting" (== (greet "x") ())))

Errors go to stderr as FILE:LINE:COLUMN, every one of them, and the tree of
what could be read is still printed.

  $ cat > broken.voxi <<'EOF'
  > type T = A |
  > f x = x == 1 == 2
  > g = "{1 +}"
  > h x = x + 1
  > EOF
  $ voxi parse broken.voxi
  (file (= g "") (= (h x) (+ x 1)))
  broken.voxi:1:13: expected a variant, found end of line
  broken.voxi:2:14: comparisons do not chain
  broken.voxi:3:10: expected an expression, found '}'
  [1]

The readings that need lookahead or reinterpretation: a context before `=>`,
qualified names, a statement turned into a pattern binding or an equation, an
update that takes the comma, and a `.` that does not touch the token before it.

  $ cat > notes.voxi <<'EOF'
  > use Http.Client as Client
  > 
  > f : Http.Session, Ord a => a -> Http.Response
  > f x =
  >   Http.Ok (Just y) = x
  >   go 0 = y
  >   pair = (r with a = s with b = 1, c = 2, d)
  >   with Http.Mock where
  >     get _ = Err Http.Timeout
  >   List.map (.status) (xs
  >     .name)
  > EOF
  $ voxi parse notes.voxi
  (file
    (use Http.Client as Client)
    (signature f (context Http.Session (Ord a)) (-> a Http.Response))
    (= (f x)
      (block
        (let (Http.Ok (Just y)) x)
        (= (go 0) y)
        (let pair (tuple (update r (= a (update s (= b 1) (= c 2)))) d))
        (with (where Http.Mock (= (get _) (Err Http.Timeout))))
        (List.map .status (xs .name)))))
