type t = { start : int; stop : int }

(* shortcut: rescans the source on every call, switch to a line index once an
   editor asks for positions in bulk *)
let line_and_column source offset =
  let line = ref 1 and column = ref 1 in
  String.iteri
    (fun index character ->
      if index < offset then
        if character = '\n' then (
          incr line;
          column := 1)
        else incr column)
    source;
  (!line, !column)
