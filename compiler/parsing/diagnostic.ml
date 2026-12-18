type related = { path : string; span : Span.t; message : string }
type t = { span : Span.t; message : string; related : related list }

let make span message = { span; message; related = [] }
let by_start (left : t) (right : t) = compare left.span.start right.span.start
