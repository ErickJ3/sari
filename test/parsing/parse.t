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

Precedence and associativity: `try` binds looser than application and tighter
than operators, `>>` and `<<` are left-associative, `++` and `->` associate to
the right, `not` covers a whole comparison, and `with` updates the result of a
pipeline. Wildcards in a statement head stay patterns.

  $ cat > precedence.voxi <<'EOF'
  > f : (a -> b) -> List a -> List b
  > f x =
  >   a = try parse x + try parse y
  >   b = g >> h << k
  >   c = "a" ++ "b" ++ "c"
  >   d = not x == y
  >   e = xs |> List.map f with size = 1
  >   l = \x (Just _) -> x + 1
  >   go _ [_, y] = y
  >   a
  > EOF
  $ voxi parse precedence.voxi
  (file
    (signature f (-> (-> a b) (-> (List a) (List b))))
    (= (f x)
      (block
        (let a (+ (try (parse x)) (try (parse y))))
        (let b (<< (>> g h) k))
        (let c (++ "a" (++ "b" "c")))
        (let d (not (== x y)))
        (let e (update (|> xs (List.map f)) (= size 1)))
        (let l (\ x (Just _) -> (+ x 1)))
        (= (go _ (list _ y)) y)
        a)))

A class method keeps its default equations under its signature, and an
instance takes a qualified or parenthesized type. An instance may have no
equations.

  $ cat > classes.voxi <<'EOF'
  > class Show a
  >   show : a -> Text
  >   debug : a -> Text
  >   debug x = "<" ++ show x ++ ">"
  >   debug [] = "[]"
  >   size : a -> Int
  > 
  > instance Show Http.Status
  >   show _ = "status"
  > 
  > instance Show (Maybe a)
  >   show _ = "maybe"
  > 
  > instance Show Int
  > EOF
  $ voxi parse classes.voxi
  (file
    (class Show a
      (method (signature show (-> a Text)))
      (method
        (signature debug (-> a Text))
        (= (debug x) (++ "<" (++ (show x) ">")))
        (= (debug (list)) "[]"))
      (method (signature size (-> a Int))))
    (instance Show Http.Status (= (show _) "status"))
    (instance Show (Maybe a) (= (show _) "maybe"))
    (instance Show Int))

The fixes for a block whose last statement is not an expression, `_` outside a
pattern, and a `use` after a broken declaration.

  $ cat > rejected.voxi <<'EOF'
  > f =
  >   y = "{1 +}"
  >   z = 2
  > _ x = 1
  > g = _
  > h = )
  > use Net
  > EOF
  $ voxi parse rejected.voxi
  (file (= f (block (let y "") (let z 2))) (= g _))
  rejected.voxi:2:12: expected an expression, found '}'
  rejected.voxi:3:3: a block must end with an expression
  rejected.voxi:4:1: '_' can only be a pattern
  rejected.voxi:5:5: '_' can only be a pattern
  rejected.voxi:6:5: expected an expression, found ')'
  rejected.voxi:7:1: a use must come before every declaration
  [1]

A list with a bar after its items has those items in front of the list after
the bar, in a pattern, in an expression and in a local equation, which is
read as an expression first.

  $ cat > cons.voxi <<'EOF'
  > f [x | xs] = [x, x | xs]
  > g [a, b | [c]] = [a | g [b, c]]
  > h =
  >   go [_ | rest] = rest
  >   [y | ys] = go [1 | []]
  >   y
  > EOF
  $ voxi parse cons.voxi
  (file
    (= (f (list x | xs)) (list x x | xs))
    (= (g (list a b | (list c))) (list a | (g (list b c))))
    (= h
      (block
        (= (go (list _ | rest)) rest)
        (let (list y | ys) (go (list 1 | (list))))
        y)))

A type with no definition parses. The checker accepts it only in a standard
module.

  $ cat > primitive.voxi <<'EOF'
  > type Int
  > type List a
  > EOF
  $ voxi parse primitive.voxi
  (file (type Int) (type (List a)))

Source files must be UTF-8. Malformed bytes in a text literal, a comment or
between tokens are reported where they start, and lexing goes on.

  $ printf 'a = "caf\xc3\xa9 \xe2\x82\xac \xf0\x9f\x98\x80" -- \xf0\x9f\x98\x80\nb = "\xc0\xaf"\nc = 1 -- \xed\xa0\x80\nd = \xff 2\n' > bytes.voxi
  $ voxi lex bytes.voxi > /dev/null
  bytes.voxi:2:6: invalid UTF-8
  bytes.voxi:3:10: invalid UTF-8
  bytes.voxi:4:5: invalid UTF-8
  [1]

An invalid byte inside an interpolation is reported once.

  $ printf 'a = "{\xff 1}"\n' > interpolated.voxi
  $ voxi parse interpolated.voxi > /dev/null
  interpolated.voxi:1:7: invalid UTF-8
  [1]
