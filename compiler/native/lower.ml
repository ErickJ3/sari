(* The typed tree to [Ir]. Each top-level function, instance method,
   lambda, local function and handler operation becomes one [Ir.fn].
   A closure captures the outer variables its body names; an implicit
   argument (a dictionary or a handler) is a variable like any other, so a
   function value keeps the handlers of the place it was written. *)

open Ir
open Lower_state
open Lower_expr

let arity (clauses : Typed.clause list) =
  List.length (List.hd clauses).parameters

(* What the standard library leaves to the implementation and this backend
   does not provide. *)
let missing (modules : Typed.module_ list) =
  let declarations =
    List.concat_map (fun (m : Typed.module_) -> m.declarations) modules
  in
  let classes =
    List.filter_map
      (function
        | Typed.Class { name; methods; defaults; _ } ->
            Some (name, (methods, defaults))
        | _ -> None)
      declarations
  in
  let foreign_capability name =
    List.exists
      (fun (m : Typed.module_) ->
        List.exists
          (fun (binding : Foreign_binding.t) -> binding.trust = Operation name)
          m.foreign)
      modules
  in
  List.concat_map
    (function
      | Typed.Function { name; clauses = []; _ } ->
          if List.mem_assoc name primitives then [] else [ name ]
      | Capability { name; _ }
        when List.mem_assoc name Host.entries || foreign_capability name ->
          []
      | Instance { class_; type_; methods } ->
          let all, defaults = List.assoc class_ classes in
          List.filter_map
            (fun m ->
              if
                List.mem_assoc m methods || List.mem_assoc m defaults
                || List.mem_assoc (class_, type_, m) method_primitives
              then None
              else Some (Printf.sprintf "%s %s %s" class_ type_ m))
            all
      | Capability { name; operations } -> (
          match List.assoc_opt name handlers with
          | None -> [ name ]
          | Some defined ->
              List.filter_map
                (fun op ->
                  if List.mem_assoc op defined then None
                  else Some (name ^ "." ^ op))
                operations)
      | _ -> [])
    declarations

exception Too_large of string

(* The cell header keeps the tag and the field count in 16 bits each, and
   the tags from 0xFFFB up mark the cells that are not constructors. *)
let tag_limit = 0xFFFB
let field_limit = 0xFFFF
let too_large fmt = Printf.ksprintf (fun s -> raise (Too_large s)) fmt

let check_cells (f : fn) =
  let check count =
    if count > field_limit then
      too_large "%s builds a cell of %d values; a cell holds at most %d" f.name
        count field_limit
  in
  let rec go = function
    | Let (_, rhs, e) ->
        (match rhs with
        | Alloc { args = values; _ } | Closure { captures = values; _ } ->
            check (List.length values)
        | _ -> ());
        go e
    | Dup (_, e) | Drop (_, e) | Drop_taken (_, _, e) | Free_token (_, e) ->
        go e
    | If (_, a, b) | Join (_, a, b) ->
        go a;
        go b
    | Jump _ | Return _ | Tail _ | Loop _ | Unreachable -> ()
  in
  go f.body

(* [constants] pairs the C name of each constant with its Sari name;
   [widest] is the most fields a constructor takes; the first [own] of
   [fns] come from the root module. *)
type output = {
  fns : fn list;
  statics : static list;
  constants : (string * string) list;
  widest : int;
  tags : (string, int) Hashtbl.t;
  next_var : var;
  own : int;
  foreign : Foreign_binding.t list;
}

(* The real handler that a provider's entry builds, as one static object.
   The entry is a handler literal whose operations name only the raw
   capability, which is a static object of the generated wrappers. So each
   operation is a closure without captures, and installing the handler
   allocates nothing. *)
let provided p declarations foreign capability (entry : Host.entry) =
  static p ("handler:" ^ capability) (fun () ->
      let raw = entry.raw in
      let operations =
        match
          List.find_map
            (function
              | Typed.Function { name; clauses = [ { body; _ } ]; _ }
                when name = entry.function_ ->
                  Option.map snd (Foreign.handler_literal body)
              | _ -> None)
            declarations
        with
        | Some operations -> operations
        | None -> unsupported ("no real provider for " ^ capability)
      in
      let wrapper name =
        match
          List.find_opt
            (fun (b : Foreign_binding.t) -> b.id = raw ^ "." ^ name)
            foreign
        with
        | Some b ->
            ( name,
              Primitive
                {
                  c = Wrapper.boxed b;
                  arity = List.length b.arguments;
                  borrows = true;
                } )
        | None -> unsupported ("no foreign operation " ^ raw ^ "." ^ name)
      in
      let wrappers = List.map wrapper (Hashtbl.find p.capabilities raw) in
      let raw_handler =
        static_object p ("handler " ^ raw)
          (List.map (fun (_, impl) -> impl_closure p impl) wrappers)
      in
      Hashtbl.replace p.raw_handlers raw_handler wrappers;
      let ctx = { name = "sr_program"; outer = None; captured = [] } in
      let env =
        SMap.singleton raw { atom = Static raw_handler; known = None }
      in
      let operation name =
        let field = ref None in
        ignore
          (closure p ctx env (List.assoc name operations) (fun atom _ ->
               field := Some atom;
               Unreachable));
        match !field with
        | Some (Static atom) -> atom
        | _ -> unsupported ("a provider operation that captures: " ^ name)
      in
      static_object p ("handler " ^ capability)
        (List.map operation (Hashtbl.find p.capabilities capability)))

(* The program whose entry point, [sr_program], calls [main] with the real
   handlers its context names and the list of arguments. *)
let program (modules : Typed.module_ list) ~main:(main_name, main_implicits) =
  let p =
    {
      globals = Hashtbl.create 64;
      methods = Hashtbl.create 64;
      classes = Hashtbl.create 16;
      capabilities = Hashtbl.create 16;
      records = Hashtbl.create 16;
      tags = Hashtbl.create 64;
      shapes = Hashtbl.create 64;
      statics = [];
      static_names = Hashtbl.create 64;
      instances = Hashtbl.create 16;
      raw_handlers = Hashtbl.create 4;
      literals = Hashtbl.create 16;
      generics = Hashtbl.create 16;
      specializations = Hashtbl.create 16;
      fns = [];
      constants = [];
      widest = 0;
      counter = 0;
    }
  in
  let declarations =
    List.concat_map (fun (m : Typed.module_) -> m.declarations) modules
  in
  let class_defaults = Hashtbl.create 16 in
  List.iter
    (function
      | Typed.Type { name; constructors } -> (
          let cells =
            List.length
              (List.filter
                 (fun (c : Typed.constructor) -> c.arity > 0)
                 constructors)
          in
          List.iter
            (fun (c : Typed.constructor) ->
              if c.arity > 0 && c.tag >= tag_limit then
                too_large
                  "type %s has %d constructors; one with fields must be among \
                   the first %d"
                  name (List.length constructors) tag_limit;
              if c.arity > field_limit then
                too_large
                  "constructor %s has %d fields; a cell holds at most %d"
                  c.constructor c.arity field_limit;
              if Hashtbl.mem p.shapes c.constructor then
                invalid_arg ("Lower.program: two types declare " ^ c.constructor);
              Hashtbl.replace p.tags c.constructor c.tag;
              Hashtbl.replace p.shapes c.constructor
                (if c.arity = 0 then Ir.Immediate
                 else if cells = 1 then Sole_cell
                 else Cell);
              p.widest <- max p.widest c.arity)
            constructors;
          match constructors with
          | [ { fields = _ :: _ as fields; tag; _ } ] ->
              Hashtbl.replace p.records name (tag, fields)
          | _ -> ())
      | Class { name; methods; defaults; implicit } ->
          Hashtbl.replace p.classes name methods;
          Hashtbl.replace class_defaults name (defaults, implicit)
      | Capability { name; operations } ->
          Hashtbl.replace p.capabilities name operations
      | _ -> ())
    declarations;
  let bodies = ref [] in
  let declare = function
    | Typed.Function { name; _ }
      when List.exists
             (fun (_, (entry : Host.entry)) -> entry.function_ = name)
             Host.entries ->
        ()
    | Typed.Function { name; clauses = []; _ } -> (
        match List.assoc_opt name primitives with
        | Some (c, arity, borrows) ->
            Hashtbl.replace p.globals name (Primitive { c; arity; borrows })
        | None -> unsupported ("no primitive " ^ name))
    | Function { name; implicits; clauses; type_ } ->
        let c = new_name p "g" name in
        let params = arity clauses in
        if params = 0 && implicits = [] then (
          Hashtbl.replace p.globals name (Constant ("caf_" ^ c));
          p.constants <- (c, short name) :: p.constants)
        else (
          Hashtbl.replace p.globals name
            (User { c; implicits = List.length implicits; params });
          if implicits <> [] then
            Hashtbl.replace p.generics c (name, implicits, type_, clauses));
        bodies :=
          (c, implicits, Fun.const SMap.empty, Some type_, clauses) :: !bodies
    | Instance { class_; type_; methods } ->
        let defaults, implicit = Hashtbl.find class_defaults class_ in
        List.iter
          (fun m ->
            let user clauses env =
              let c = new_name p "m" (class_ ^ "_" ^ type_ ^ "_" ^ m) in
              Hashtbl.replace p.methods (class_, type_, m)
                (User { c; implicits = 0; params = arity clauses });
              bodies := (c, [], env, None, clauses) :: !bodies
            in
            match (List.assoc_opt m methods, List.assoc_opt m defaults) with
            | Some clauses, _ -> user clauses (Fun.const SMap.empty)
            | None, Some clauses ->
                user clauses (fun () ->
                    SMap.singleton implicit
                      {
                        atom = Static (dictionary p class_ type_);
                        known = None;
                      })
            | None, None -> (
                match List.assoc_opt (class_, type_, m) method_primitives with
                | Some (c, arity, borrows) ->
                    Hashtbl.replace p.methods (class_, type_, m)
                      (Primitive { c; arity; borrows })
                | None ->
                    unsupported
                      (Printf.sprintf "no method %s %s %s" class_ type_ m)))
          (Hashtbl.find p.classes class_)
    | _ -> ()
  in
  let raw = Bootstrap.raw_capabilities main_implicits in
  let foreign =
    List.concat_map (fun (m : Typed.module_) -> m.foreign) modules
    |> List.filter (fun (b : Foreign_binding.t) ->
        match b.trust with
        | Trusted_pure -> true
        | Operation capability -> List.mem capability raw)
  in
  List.iter
    (fun (b : Foreign_binding.t) ->
      Hashtbl.replace p.globals b.id
        (Primitive
           {
             c = Wrapper.boxed b;
             arity = List.length b.arguments;
             borrows = true;
           }))
    foreign;
  let root, imported = (List.hd modules, List.tl modules) in
  List.iter declare root.declarations;
  let root_bodies = List.length !bodies in
  List.iter
    (fun (m : Typed.module_) -> List.iter declare m.declarations)
    imported;
  let own = ref 0 in
  List.iteri
    (fun i (name, implicits, env, type_, clauses) ->
      function_body p ~name ~dynamic:implicits ~env:(env ()) ?type_ clauses;
      if i + 1 = root_bodies then own := List.length p.fns)
    (List.rev !bodies);
  let arguments = fresh p in
  let handlers =
    List.map
      (fun c ->
        match List.assoc_opt c Host.entries with
        | Some entry -> Static (provided p declarations foreign c entry)
        | None -> Static (real_handler p c))
      main_implicits
  in
  let body =
    match global p main_name with
    | Constant getter ->
        bind p
          (Prim { name = getter; args = []; borrows = true; array = false })
          (fun main -> Tail (Call (main, [ Var arguments ])))
    | User { c; _ } -> Tail (Known (c, Direct, handlers @ [ Var arguments ]))
    | Primitive _ -> unsupported "a primitive main"
  in
  p.fns <-
    {
      name = "sr_program";
      form = Direct;
      params = [ arguments ];
      borrowed = [];
      unboxed = [];
      returns = None;
      body;
    }
    :: p.fns;
  List.iter check_cells p.fns;
  let fns =
    Unbox.program
      ~fresh:(fun () -> fresh p)
      ~literal:(Hashtbl.find_opt p.literals)
      ~foreign:(List.map (fun b -> (Wrapper.boxed b, Wrapper.form b)) foreign)
      (Inline.program ~fresh:(fun () -> fresh p) (List.rev p.fns))
  in
  {
    fns;
    statics = List.rev p.statics;
    constants = List.rev p.constants;
    widest = p.widest;
    tags = p.tags;
    next_var = p.counter;
    own = !own;
    foreign;
  }
