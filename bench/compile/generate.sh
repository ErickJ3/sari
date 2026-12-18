#!/bin/sh
# Writes a generated package to DIR/package and a single file to
# DIR/single.voxi, for measuring the compiler.
#
#   sh bench/compile/generate.sh DIR [MODULES [LINES]]
#
# The package has MODULES modules Lib/M1 ... Lib/MN of about LINES lines each,
# a module Shared of the same size that every one of them uses, and a main
# that uses them all. Lib/Mi also uses its parent Lib/M(i/2), so the modules
# form a binary tree and those above N/2, such as Lib/MN, are leaves: only
# main uses them. single.voxi is one file of about LINES lines with a main.
set -eu

[ $# -ge 1 ] && [ $# -le 3 ] || {
  echo "usage: sh bench/compile/generate.sh DIR [MODULES [LINES]]" >&2
  exit 2
}
dir=$1
modules=${2:-50}
lines=${3:-200}
unit_lines=31
units=$((lines / unit_lines))
[ "$units" -ge 1 ] || units=1

# One unit of declarations, numbered $1; $2 prefixes the names of Shared and
# $3 is the function the unit's step adds to.
unit() {
  q=$2
  cat <<EOF
type Shape$1
  = Dot$1 Int
  | Box$1 Int Int

type Item$1 =
  name : Text
  count : Int

instance ${q}Describe Shape$1
  describe (Dot$1 n) = "dot {n}"
  describe (Box$1 width height) = "box {width} by {height}"

area$1 : Shape$1 -> Int
area$1 shape =
  when shape is
    Dot$1 n -> ${q}scale n
    Box$1 width height -> width * height + $1

total$1 : List Shape$1 -> Int
total$1 shapes =
  shapes
    |> List.map area$1
    |> List.fold (\sum value -> sum + value) 0

label$1 : Item$1 -> Text
label$1 item = "{item.name}: {item.count} {${q}describe (Dot$1 item.count)}"

step$1 : Int -> Int
step$1 n =
  shapes = total$1 [Dot$1 n, Box$1 n $1]
  shapes + Text.length (label$1 (Item$1 "a" n)) + $3 n

EOF
}

# The units of one module, ending in an entry function that adds them up on
# top of the function $2.
units() {
  previous=$2
  k=1
  while [ $k -le "$units" ]; do
    unit $k "$1" "$previous"
    previous=step$k
    k=$((k + 1))
  done
  printf 'entry : Int -> Int\nentry n = %s n\n' "$previous"
}

shared() {
  cat <<'EOF'
class Describe a
  describe : a -> Text

scale : Int -> Int
scale n = n * 2 + 1

EOF
}

rm -rf "$dir/package"
mkdir -p "$dir/package/Lib"
echo "package Generated" >"$dir/package/voxi.pkg"
{ shared; units "" scale; } >"$dir/package/Shared.voxi"
i=1
while [ $i -le "$modules" ]; do
  {
    echo "use Shared"
    if [ $i -gt 1 ]; then
      echo "use Lib.M$((i / 2)) as Parent"
      echo
      units Shared. Parent.entry
    else
      echo
      units Shared. Shared.entry
    fi
  } >"$dir/package/Lib/M$i.voxi"
  i=$((i + 1))
done
{
  i=1
  while [ $i -le "$modules" ]; do
    echo "use Lib.M$i"
    i=$((i + 1))
  done
  echo
  echo "main : Console => List Text -> ()"
  echo "main _ ="
  echo "  sum1 = Lib.M1.entry 1"
  i=2
  while [ $i -le "$modules" ]; do
    echo "  sum$i = sum$((i - 1)) + Lib.M$i.entry 1"
    i=$((i + 1))
  done
  echo "  Console.print \"{sum$modules}\""
} >"$dir/package/main.voxi"

{
  shared
  units "" scale
  echo
  echo "main : Console => List Text -> ()"
  echo 'main _ = Console.print "{entry 1}"'
} >"$dir/single.voxi"
