(* A C symbol of the program: a function, the static closure of a direct
   function, a constant's getter or a static object. *)
type symbol =
  | Function of string
  | Closure_of of string
  | Getter of string
  | Object of string

(* A C unit: its functions and statics in program order, and the symbols
   of other units that they name. *)
type part = {
  fns : Ir.fn list;
  statics : Ir.static list;
  imports : symbol list;
}

(* At most [units] parts of [fns], whose emitted C [size] measures, with
   the [statics] they name and the getters of [constants]. *)
val split :
  units:int ->
  size:(Ir.fn -> int) ->
  constants:string list ->
  Ir.static list ->
  Ir.fn list ->
  part list
