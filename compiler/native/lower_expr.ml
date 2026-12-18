open Ir
open Lower_state
open Lower_pattern

let rec values p ctx env (es : Typed.expression list) k =
  match es with
  | [] -> k []
  | e :: rest ->
      value p ctx env e (fun a ->
          values p ctx env rest (fun atoms -> k (a :: atoms)))

and leaf mode atom = match mode with Tail -> Return atom | Jump -> Jump atom

and finish p ctx mode rhs =
  match (mode, rhs) with
  | Jump, _ -> bind p rhs (fun a -> Jump a)
  | Tail, Known (name, _, args) when name = ctx.name -> Loop args
  | Tail, ((Known _ | Call _) as call) -> Tail call
  | Tail, _ -> bind p rhs (fun a -> Return a)

and clauses_body p ctx env subjects (clauses : Typed.clause list) mode =
  match clauses with
  | [] -> Unreachable
  | clause :: rest ->
      let tests, binds = match_patterns p subjects clause.parameters in
      let body =
        bind_fields p env binds (fun env -> into p ctx env mode clause.body)
      in
      if tests = [] then body
      else If (tests, body, clauses_body p ctx env subjects rest mode)

and into p ctx env mode (e : Typed.expression) =
  let is_true v = [ ((v, []), tag_test p "Prelude.True") ] in
  match e.kind with
  | Apply (callee, args) ->
      call p ctx env callee (`Exprs args) (finish p ctx mode)
  | Pipe (argument, callee) ->
      value p ctx env argument (fun a ->
          call p ctx env callee (`Atoms [ a ]) (finish p ctx mode))
  | If (condition, yes, no) ->
      value p ctx env condition (fun a ->
          as_var p a (fun v ->
              If (is_true v, into p ctx env mode yes, into p ctx env mode no)))
  | When (subject, branches) ->
      value p ctx env subject (fun a ->
          as_var p a (fun v ->
              clauses_body p ctx env [ v ]
                (List.map
                   (fun (pat, body) -> { Typed.parameters = [ pat ]; body })
                   branches)
                mode))
  | And (left, right) ->
      value p ctx env left (fun a ->
          as_var p a (fun v ->
              If
                ( is_true v,
                  into p ctx env mode right,
                  leaf mode (Static (enum (false_tag p))) )))
  | Or (left, right) ->
      value p ctx env left (fun a ->
          as_var p a (fun v ->
              If
                ( is_true v,
                  leaf mode (Static (enum (true_tag p))),
                  into p ctx env mode right )))
  | Block statements -> block p ctx env mode statements
  | _ -> value p ctx env e (leaf mode)

and block p ctx env mode (statements : Typed.statement list) =
  match statements with
  | [] -> unsupported "an empty block"
  | [ Expression last ] -> into p ctx env mode last
  | With handlers :: rest ->
      values p ctx env handlers (fun atoms ->
          let env =
            List.fold_left2
              (fun env (handler : Typed.expression) atom ->
                SMap.add (type_head handler.type_) { atom; known = None } env)
              env handlers atoms
          in
          block p ctx env mode rest)
  | Binding (pat, e) :: rest ->
      value p ctx env e (fun a ->
          as_var p a (fun v ->
              let _, binds = match_patterns p [ v ] [ pat ] in
              bind_fields p env binds (fun env -> block p ctx env mode rest)))
  | Local_function (name, clauses) :: rest ->
      closure p ctx env ~self:name clauses (fun atom known ->
          block p ctx (SMap.add name { atom; known = Some known } env) mode rest)
  | Expression e :: rest ->
      value p ctx env e (fun _ -> block p ctx env mode rest)

(* A closure over [clauses]; [self] names it inside its own body. *)
and closure p ctx env ?self (clauses : Typed.clause list) k =
  let arity = List.length (List.hd clauses).parameters in
  let code = new_name p "fn" (Option.value self ~default:"lambda") in
  let self_var = fresh p in
  let inner = { name = code; outer = Some (ctx, env); captured = [] } in
  let params = List.init arity (fun _ -> fresh p) in
  let env0 =
    match self with
    | Some name ->
        SMap.singleton name { atom = Var self_var; known = Some (code, arity) }
    | None -> SMap.empty
  in
  let body = clauses_body p inner env0 params clauses Tail in
  let body =
    List.fold_right
      (fun (index, (_, binding, _)) body ->
        match binding.atom with
        | Var v -> Let (v, Captured (self_var, index), body)
        | Static _ -> body)
      (List.mapi (fun i c -> (i, c)) inner.captured)
      body
  in
  p.fns <-
    {
      name = code;
      form = Code;
      params = self_var :: params;
      borrowed = [];
      unboxed = [];
      returns = None;
      body;
    }
    :: p.fns;
  match List.map (fun (_, _, outer) -> outer) inner.captured with
  | [] ->
      let atom =
        define p ~names:[ code ] "sr_closure" (code ^ "_clo")
          (Printf.sprintf "{SR_STATIC(SR_CLOSURE), %s, %d}" code arity)
      in
      k (Static atom) (code, arity)
  | captures ->
      bind p
        (Closure { code; arity; captures })
        (fun atom -> k atom (code, arity))

(* A top-level function: its implicits named in [dynamic] are parameters
   before its own, the others are bound in [env]. Given its [type_], its
   [Int] and [Float] parameters and result are C scalars, unless it takes
   no parameter (a constant's getter returns a boxed value). *)
and function_body p ~name ~dynamic ~env ?type_ (clauses : Typed.clause list) =
  let ctx = { name; outer = None; captured = [] } in
  let implicit_vars = List.map (fun _ -> fresh p) dynamic in
  let env =
    List.fold_left2
      (fun env implicit v ->
        SMap.add implicit { atom = Var v; known = None } env)
      env dynamic implicit_vars
  in
  let params =
    List.init (List.length (List.hd clauses).parameters) (fun _ -> fresh p)
  in
  let body = clauses_body p ctx env params clauses Tail in
  let kinds, returns =
    match type_ with
    | Some type_ when params <> [] -> signature (List.length params) type_
    | _ -> (List.map (Fun.const None) params, None)
  in
  p.fns <-
    {
      name;
      form = Direct;
      params = implicit_vars @ params;
      borrowed = [];
      unboxed =
        List.filter_map
          (fun (v, kind) -> Option.map (fun s -> (v, s)) kind)
          (List.combine params kinds);
      returns;
      body;
    }
    :: p.fns

(* A direct call of [c] with a static dictionary among [implicits] calls a
   copy of [c] with those dictionaries bound, whose method calls on them are
   known calls. The copies are made once per set of dictionaries, at most
   [max_specializations] per function, and only of functions whose clauses
   span at most [max_specialized_size] bytes of source, which bounds the code
   they add. Returns the function to call and the implicits it still takes. *)
and specialized p c implicits =
  let max_specializations = 8 and max_specialized_size = 1000 in
  let statics =
    List.map
      (function
        | Static atom when Hashtbl.mem p.instances atom -> Some atom | _ -> None)
      implicits
  in
  let dynamic =
    List.filter_map Fun.id
      (List.map2
         (fun atom static -> if Option.is_none static then Some atom else None)
         implicits statics)
  in
  match Hashtbl.find_opt p.generics c with
  | Some (name, names, type_, clauses) when List.exists Option.is_some statics
    -> (
      let copies = Hashtbl.find_all p.specializations c in
      let size =
        List.fold_left
          (fun size (clause : Typed.clause) ->
            size + clause.body.span.stop - clause.body.span.start)
          0 clauses
      in
      match List.assoc_opt statics copies with
      | Some copy -> (copy, dynamic)
      | None
        when List.length copies >= max_specializations
             || size > max_specialized_size ->
          (c, implicits)
      | None ->
          let types =
            List.filter_map
              (Option.map (fun atom -> snd (Hashtbl.find p.instances atom)))
              statics
          in
          let copy = new_name p "s" (String.concat "_" (name :: types)) in
          Hashtbl.add p.specializations c (statics, copy);
          let env, dynamic_names =
            List.fold_right2
              (fun implicit static (env, names) ->
                match static with
                | Some atom ->
                    ( SMap.add implicit { atom = Static atom; known = None } env,
                      names )
                | None -> (env, implicit :: names))
              names statics (SMap.empty, [])
          in
          (* An implicit [Class a] whose instance is [Class T] makes [a]
             stand for [T] in the copy's type. *)
          let instance_types =
            List.concat
              (List.map2
                 (fun implicit static ->
                   match (static, String.split_on_char ' ' implicit) with
                   | Some atom, [ _; variable ] ->
                       let _, type_ = Hashtbl.find p.instances atom in
                       [ (variable, Types.Con type_) ]
                   | _ -> [])
                 names statics)
          in
          function_body p ~name:copy ~dynamic:dynamic_names ~env
            ~type_:(Types.substitute instance_types type_)
            clauses;
          (copy, dynamic))
  | _ -> (c, implicits)

and evidence p ctx env refs =
  List.map
    (fun (r : Typed.evidence ref) ->
      match !r with
      | Instance { class_; type_ } -> Static (dictionary p class_ type_)
      | Implicit name -> (lookup p ctx env name).atom
      | Structural -> Static "(V)&sr_eq_dictionary"
      | Unresolved -> unsupported "an unresolved class constraint")
    refs

(* A constraint whose dictionary is a static one, as in the body of a default
   method, resolves to that instance. *)
and resolved p ctx env (r : Typed.evidence ref) : Typed.evidence =
  match !r with
  | Implicit name -> (
      match (lookup p ctx env name).atom with
      | Static atom -> (
          match Hashtbl.find_opt p.instances atom with
          | Some (class_, type_) -> Instance { class_; type_ }
          | None -> !r)
      | Var _ -> !r)
  | evidence -> evidence

and impl_value p impl implicits k =
  match impl with
  | Primitive { c; arity; borrows } ->
      k (Static (primitive_closure p c arity borrows))
  | Constant getter ->
      bind p
        (Prim { name = getter; args = []; borrows = true; array = false })
        k
  | User { c; params = 0; _ } -> bind p (Known (c, Direct, implicits)) k
  | User { c; _ } when implicits = [] -> k (Static (closure_of c))
  | User { c; _ } -> bind p (Call (Static (closure_of c), implicits)) k

and global p name =
  match Hashtbl.find_opt p.globals name with
  | Some impl -> impl
  | None -> unsupported ("unknown function " ^ name)

and value p ctx env (e : Typed.expression) k =
  match e.kind with
  | Local name -> k (lookup p ctx env name).atom
  | Global { name; evidence = refs } ->
      impl_value p (global p name) (evidence p ctx env refs) k
  | Method { class_; name; evidence = r } -> (
      match resolved p ctx env r with
      | Instance { class_; type_ } ->
          impl_value p (method_impl p class_ type_ name) [] k
      | Implicit implicit ->
          as_var p (lookup p ctx env implicit).atom (fun v ->
              bind p
                (Member (v, index_of name (Hashtbl.find p.classes class_)))
                k)
      | Structural -> k (Static "(V)&sr_equal_closure")
      | Unresolved -> unsupported "an unresolved class constraint")
  | Operation { capability; name } ->
      as_var p (lookup p ctx env capability).atom (fun v ->
          bind p
            (Member (v, index_of name (Hashtbl.find p.capabilities capability)))
            k)
  | Constructor { tag; arity = 0; _ } -> k (Static (enum tag))
  | Constructor { tag; arity; _ } ->
      k (Static (constructor_closure p tag arity))
  | Int n -> k (int_atom p n)
  | Float x -> k (float_atom p x)
  | Text parts ->
      let rec go acc = function
        | [] -> (
            match List.rev acc with
            | [] -> k (text_atom p "")
            | [ single ] -> k single
            | atoms ->
                bind p
                  (Prim
                     {
                       name = "sr_concat";
                       args = atoms;
                       borrows = true;
                       array = true;
                     })
                  k)
        | Typed.Literal s :: rest -> go (text_atom p s :: acc) rest
        | Part part :: rest ->
            value p ctx env part (fun a -> go (a :: acc) rest)
      in
      go [] parts
  | Field_function name ->
      let argument =
        match Types.repr e.type_ with
        | Arrow (argument, _) -> argument
        | _ -> unsupported "a field function that is not a function"
      in
      k (Static (field_closure p (fst (field_index p argument name))))
  | Field (r, name) ->
      value p ctx env r (fun a ->
          as_var p a (fun v ->
              let index, count = field_index p r.type_ name in
              bind p
                (Field { path = (v, [ index ]); count; borrowed = false })
                k))
  | Update (r, updates) ->
      value p ctx env r (fun a ->
          as_var p a (fun v ->
              values p ctx env (List.map snd updates) (fun atoms ->
                  let tag, fields = record p r.type_ in
                  let count = List.length fields in
                  let updated = List.combine (List.map fst updates) atoms in
                  let rec build index acc = function
                    | [] ->
                        bind p
                          (Alloc { tag; args = List.rev acc; token = None })
                          k
                    | field :: rest -> (
                        match List.assoc_opt field updated with
                        | Some atom -> build (index + 1) (atom :: acc) rest
                        | None ->
                            bind p
                              (Field
                                 {
                                   path = (v, [ index ]);
                                   count;
                                   borrowed = false;
                                 })
                              (fun atom -> build (index + 1) (atom :: acc) rest)
                        )
                  in
                  build 0 [] fields)))
  | Unit -> k (Static "SR_UNIT")
  | Tuple items ->
      values p ctx env items (fun atoms ->
          bind p (Alloc { tag = 0; args = atoms; token = None }) k)
  | List (items, tail) ->
      values p ctx env
        (items @ Option.to_list tail)
        (fun atoms ->
          let rec build tail = function
            | [] -> k tail
            | item :: rest ->
                bind p
                  (Alloc { tag = 0; args = [ item; tail ]; token = None })
                  (fun cell -> build cell rest)
          in
          match (List.rev atoms, tail) with
          | last :: items, Some _ -> build last items
          | items, _ -> build (Static "SR_NIL") items)
  | Try operand ->
      value p ctx env operand (fun a ->
          as_var p a (fun v ->
              let success =
                match type_head operand.type_ with
                | "Prelude.Result" -> "Prelude.Ok"
                | _ -> "Prelude.Just"
              in
              If
                ( [ ((v, []), tag_test p success) ],
                  bind p
                    (Field { path = (v, [ 0 ]); count = 1; borrowed = false })
                    k,
                  Return (Var v) )))
  | Not operand ->
      value p ctx env operand (fun a ->
          bind p
            (Prim
               { name = "sr_not"; args = [ a ]; borrows = true; array = false })
            k)
  | Equal (left, right) | Not_equal (left, right) ->
      let kind =
        match fst (Types.spine left.type_) with
        | Types.Con "Prelude.Int" -> "sr_int_"
        | Types.Con "Prelude.Float" -> "sr_float_"
        | _ -> "sr_"
      in
      let name =
        kind ^ match e.kind with Equal _ -> "equal" | _ -> "not_equal"
      in
      values p ctx env [ left; right ] (fun args ->
          bind p (Prim { name; args; borrows = true; array = false }) k)
  | Compare { operator; compare; left; right } ->
      let suffix =
        match operator with
        | "<" -> "lt"
        | "<=" -> "le"
        | ">" -> "gt"
        | _ -> "ge"
      in
      let direct =
        match compare.kind with
        | Method { evidence = r; _ } -> (
            match resolved p ctx env r with
            | Instance { type_ = "Prelude.Int"; _ } -> Some "int"
            | Instance { type_ = "Prelude.Float"; _ } -> Some "float"
            | Instance { type_ = "Prelude.Text"; _ } -> Some "text"
            | _ -> None)
        | _ -> None
      in
      values p ctx env [ left; right ] (fun args ->
          match direct with
          | Some type_ ->
              bind p
                (Prim
                   {
                     name = Printf.sprintf "sr_%s_%s" type_ suffix;
                     args;
                     borrows = true;
                     array = false;
                   })
                k
          | None ->
              call p ctx env compare (`Atoms args) (fun rhs ->
                  bind p rhs (fun order ->
                      bind p
                        (Prim
                           {
                             name = "sr_sign_" ^ suffix;
                             args = [ order ];
                             borrows = true;
                             array = false;
                           })
                        k)))
  | Compose { forward; left; right } ->
      values p ctx env [ left; right ] (fun atoms ->
          let args = if forward then atoms else List.rev atoms in
          bind p
            (Prim { name = "sr_compose"; args; borrows = false; array = false })
            k)
  | Lambda (parameters, body) ->
      closure p ctx env [ { parameters; body } ] (fun atom _ -> k atom)
  | Handler { capability; operations } ->
      let rec go acc = function
        | [] -> bind p (Alloc { tag = 0; args = List.rev acc; token = None }) k
        | name :: rest ->
            closure p ctx env (List.assoc name operations) (fun atom _ ->
                go (atom :: acc) rest)
      in
      go [] (Hashtbl.find p.capabilities capability)
  | Apply (callee, args) ->
      call p ctx env callee (`Exprs args) (fun rhs -> bind p rhs k)
  | Pipe (argument, callee) ->
      value p ctx env argument (fun a ->
          call p ctx env callee (`Atoms [ a ]) (fun rhs -> bind p rhs k))
  | If _ | When _ | And _ | Or _ | Block _ ->
      let x = fresh p in
      Join (x, into p ctx env Jump e, k (Var x))
  | Invalid -> unsupported "an invalid expression"

(* A call of [callee]; [k] receives the call itself, so that a call in tail
   position can become a tail call. Arguments written as expressions are
   evaluated after the callee, the operand of [|>] before it. *)
and call p ctx env (callee : Typed.expression) args k =
  let with_args k' =
    match args with
    | `Exprs es -> values p ctx env es k'
    | `Atoms atoms -> k' atoms
  in
  let generic () =
    match args with
    | `Exprs es ->
        value p ctx env callee (fun f ->
            values p ctx env es (fun atoms -> k (Call (f, atoms))))
    | `Atoms atoms -> value p ctx env callee (fun f -> k (Call (f, atoms)))
  in
  let impl_call impl implicits =
    match impl with
    | Primitive { c; arity; borrows } ->
        with_args (fun atoms ->
            if List.length atoms = arity then
              k (Prim { name = c; args = atoms; borrows; array = false })
            else k (Call (Static (primitive_closure p c arity borrows), atoms)))
    | User { c; params; _ } when params > 0 ->
        with_args (fun atoms ->
            let given = List.length atoms in
            if given < params then
              k (Call (Static (closure_of c), implicits @ atoms))
            else
              let c, implicits = specialized p c implicits in
              if given = params then k (Known (c, Direct, implicits @ atoms))
              else
                let now = List.filteri (fun i _ -> i < params) atoms in
                let later = List.filteri (fun i _ -> i >= params) atoms in
                bind p
                  (Known (c, Direct, implicits @ now))
                  (fun f -> k (Call (f, later))))
    | _ -> generic ()
  in
  match callee.kind with
  | Global { name; evidence = refs } -> (
      match global p name with
      | Constant _ -> generic ()
      | impl -> impl_call impl (evidence p ctx env refs))
  | Method { name; evidence = r; _ } -> (
      match resolved p ctx env r with
      | Instance { class_; type_ } ->
          impl_call (method_impl p class_ type_ name) []
      | Structural ->
          impl_call (Primitive { c = "sr_equal"; arity = 2; borrows = true }) []
      | Implicit _ | Unresolved -> generic ())
  | Operation { capability; name } -> (
      match (lookup p ctx env capability).atom with
      | Static atom when Hashtbl.mem p.raw_handlers atom ->
          impl_call (List.assoc name (Hashtbl.find p.raw_handlers atom)) []
      | _ -> generic ())
  | Constructor { tag; arity; _ } when arity > 0 ->
      with_args (fun atoms ->
          if List.length atoms = arity then
            k (Alloc { tag; args = atoms; token = None })
          else k (Call (Static (constructor_closure p tag arity), atoms)))
  | Local name -> (
      let binding = lookup p ctx env name in
      match binding.known with
      | Some (code, arity) ->
          with_args (fun atoms ->
              if List.length atoms = arity then
                k (Known (code, Code, binding.atom :: atoms))
              else k (Call (binding.atom, atoms)))
      | None -> with_args (fun atoms -> k (Call (binding.atom, atoms))))
  | _ -> generic ()
