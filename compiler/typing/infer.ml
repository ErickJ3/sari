open Ast
module T = Types
open Globals
open State
open Equality

let tuple arity =
  { Patterns.shape = Tuple; arity; siblings = Some [ (Patterns.Tuple, arity) ] }

(* A pattern whose type is wrong already has its error, so its group of
   cases is left out of the coverage check. *)
let rec pattern st b (p : pattern) expected : Typed.pattern * Patterns.t =
  let expect st span ~expected found =
    if not (expect st span ~expected found) then b.complete <- false
  in
  if T.erroneous expected then b.complete <- false;
  match p.value with
  | Wildcard -> (Typed.Wildcard, Patterns.Any)
  | Variable_pattern name ->
      name_type st p.span name expected;
      b.bindings <- (name, expected) :: b.bindings;
      (Typed.Bind name, Any)
  | Int_pattern text ->
      expect st p.span ~expected T.int;
      let value = int_literal st p.span text in
      (Typed.Int value, Patterns.literal (Int value))
  | Text_pattern text ->
      expect st p.span ~expected T.text;
      (Typed.Text text, Patterns.literal (Text text))
  | Unit_pattern ->
      expect st p.span ~expected T.unit;
      (Typed.Unit, Constructor (tuple 0, []))
  | Tuple_pattern patterns ->
      let types = List.map (fun _ -> T.fresh ()) patterns in
      expect st p.span ~expected (T.Tuple types);
      let typed, analysed =
        List.split (List.map2 (pattern st b) patterns types)
      in
      (Typed.Tuple typed, Constructor (tuple (List.length patterns), analysed))
  | List_pattern (patterns, tail) ->
      let element = T.fresh () in
      let list = T.list element in
      expect st p.span ~expected list;
      let typed, analysed =
        List.split (List.map (fun p -> pattern st b p element) patterns)
      in
      let typed_tail, analysed_tail =
        match tail with
        | None -> (None, Patterns.nil)
        | Some tail ->
            let typed, analysed = pattern st b tail list in
            (Some typed, analysed)
      in
      ( Typed.List (typed, typed_tail),
        List.fold_right Patterns.cons analysed analysed_tail )
  | Constructor_pattern (path, arguments) -> (
      let ignore_arguments () =
        b.complete <- false;
        List.iter (fun a -> ignore (pattern st b a (T.fresh ()))) arguments;
        (Typed.Wildcard, Patterns.Any)
      in
      match
        Option.bind (constructor_id st path)
          (Hashtbl.find_opt st.g.constructors)
      with
      | None -> ignore_arguments ()
      | Some c ->
          let types, result = constructor_type c in
          expect st p.span ~expected result;
          name_type st path.span (T.short c.id) (arrows types result);
          let arity = List.length types in
          if arity <> List.length arguments then (
            report st.env p.span
              (sprintf "%s takes %s, found %d" (dotted path.value)
                 (plural arity "argument") (List.length arguments));
            ignore_arguments ())
          else
            let typed, analysed =
              List.split (List.map2 (pattern st b) arguments types)
            in
            ( Typed.Constructor { name = c.id; tag = c.tag; arguments = typed },
              Constructor
                ( {
                    shape = Variant (T.short c.id);
                    arity;
                    siblings = Some c.siblings;
                  },
                  analysed ) ))

let new_bound () = { bindings = []; complete = true }

(* Every row is a case, with its span for "unreachable case"; [incomplete] is
   called with the cases no row matches. *)
let coverage st rows incomplete =
  ignore
    (List.fold_left
       (fun previous (span, row) ->
         if not (Patterns.useful previous row) then
           report st.env span "unreachable case";
         previous @ [ row ])
       [] rows);
  let width = match rows with (_, row) :: _ -> List.length row | [] -> 0 in
  match Patterns.missing (List.map snd rows) width with
  | [] -> ()
  | missing ->
      incomplete
        (String.concat ", "
           (List.map Patterns.show_row
              (List.filteri (fun index _ -> index < 3) missing)))

(* Consecutive equations of one name define one function; a later group of
   the same name is a duplicate and is left out. *)
let group_equations env (equations : equation list) =
  List.fold_right
    (fun (equation : equation) groups ->
      match groups with
      | (name, group) :: rest when name = equation.value.name.value ->
          (name, equation :: group) :: rest
      | _ -> (equation.value.name.value, [ equation ]) :: groups)
    equations []
  |> List.fold_left
       (fun kept ((name, group) as named) ->
         match List.assoc_opt name kept with
         | Some (earlier : equation list) ->
             let again : equation = List.hd group in
             Interface.duplicate env.Resolve.module_ again.value.name.span name
               ~first:(List.hd earlier).value.name.span;
             kept
         | None -> named :: kept)
       []
  |> List.rev

let rec infer st scope (e : expression) : Typed.expression =
  let span = e.span in
  match e.value with
  | Variable name -> (
      match List.assoc_opt name scope.locals with
      | Some type_ -> node (Typed.Local name) type_ span
      | None -> (
          match Resolve.owner_of st.env (fun i -> i.values) name with
          | Some owner -> global st scope (owner ^ "." ^ name) span name
          | None -> invalid span))
  | Constructor name -> (
      match Resolve.owner_of st.env (fun i -> i.constructors) name with
      | Some owner -> constructor_value st (owner ^ "." ^ name) span
      | None -> invalid span)
  | Int text -> node (Typed.Int (int_literal st span text)) T.int span
  | Float text ->
      node
        (Typed.Float
           (float_of_string (String.concat "" (String.split_on_char '_' text))))
        T.float span
  | Text parts ->
      node
        (Typed.Text
           (List.map
              (function
                | Literal literal -> Typed.Literal literal.value
                | Interpolation part -> Typed.Part (show_call st scope part))
              parts))
        T.text span
  | Field_function name ->
      let record = T.fresh () and result = T.fresh () in
      field st record name result span;
      node (Typed.Field_function name) (T.Arrow (record, result)) span
  | Unit -> node Typed.Unit T.unit span
  | Tuple items ->
      let items = List.map (infer st scope) items in
      node (Typed.Tuple items)
        (T.Tuple (List.map (fun (item : Typed.expression) -> item.type_) items))
        span
  | List_literal (items, tail) ->
      let element = T.fresh () in
      let list = T.list element in
      let items = List.map (fun item -> check st scope item element) items in
      let tail = Option.map (fun tail -> check st scope tail list) tail in
      node (Typed.List (items, tail)) list span
  | Access (target, member) -> (
      match Resolve.qualifiers_of target with
      | Some qualifiers -> (
          match Resolve.lookup_member st.env qualifiers member.value with
          | Found (Member owner) ->
              let id = owner ^ "." ^ member.value in
              if Resolve.is_upper member.value then constructor_value st id span
              else
                global st scope id span (dotted (qualifiers @ [ member.value ]))
          | Found (Operation { capability; operation }) ->
              operation_value st scope capability operation span
          | _ -> invalid span)
      | None ->
          let target = infer st scope target in
          let result = T.fresh () in
          field st target.type_ member.value result member.span;
          node (Typed.Field (target, member.value)) result span)
  | Application (callee, arguments) ->
      apply st scope (infer st scope callee) arguments span
  | Try operand -> try_ st scope operand span
  | Not operand -> node (Typed.Not (check st scope operand T.bool)) T.bool span
  | Binary (operator, left, right) -> binary st scope operator left right span
  | Update (target, updates) ->
      let target = infer st scope target in
      let updates =
        List.map
          (fun ((name : name), value) ->
            let type_ = T.fresh () in
            field st target.type_ name.value type_ name.span;
            name_type st name.span name.value type_;
            (name.value, check st scope value type_))
          updates
      in
      node (Typed.Update (target, updates)) target.type_ span
  | When _ | If _ | Lambda _ | Block _ -> check st scope e (T.fresh ())
  | Handler (path, equations) -> handler st scope path equations span

(* [related] explains where [expected] comes from, for a mismatch with it. *)
and check ?related st scope (e : expression) expected : Typed.expression =
  let span = e.span in
  match e.value with
  | If (condition, then_branch, else_branch) ->
      let condition = check st scope condition T.bool in
      let then_branch = check ?related st scope then_branch expected in
      let else_branch = check ?related st scope else_branch expected in
      node (Typed.If (condition, then_branch, else_branch)) expected span
  | When (subject, branches) ->
      let subject = infer st scope subject in
      let complete = ref true in
      let branches =
        List.map
          (fun ((p : pattern), body) ->
            let b = new_bound () in
            let typed, analysed = pattern st b p subject.type_ in
            if not b.complete then complete := false;
            let body =
              check ?related st
                { scope with locals = b.bindings @ scope.locals }
                body expected
            in
            ((p.span, [ analysed ]), (typed, body)))
          branches
      in
      if !complete then
        coverage st (List.map fst branches) (fun missing ->
            report st.env span
              ("when does not cover " ^ missing)
              ~related:
                [
                  {
                    path = st.env.module_.path;
                    span = subject.span;
                    message =
                      sprintf "this value has type %s" (T.show subject.type_);
                  };
                ]);
      node (Typed.When (subject, List.map snd branches)) expected span
  | Lambda (parameters, body) ->
      let arguments = List.map (fun _ -> T.fresh ()) parameters in
      let result = T.fresh () in
      let type_ = arrows arguments result in
      ignore (expect ?related st span ~expected type_);
      let b = new_bound () in
      let patterns = List.map2 (pattern st b) parameters arguments in
      let body =
        check st
          {
            scope with
            locals = b.bindings @ scope.locals;
            return = Some result;
            returns = [];
          }
          body result
      in
      if b.complete then
        coverage st
          [ (span, List.map snd patterns) ]
          (fun missing ->
            report st.env span ("lambda does not cover " ^ missing));
      node (Typed.Lambda (List.map fst patterns, body)) type_ span
  | Block statements -> block ?related st scope statements expected span
  | Binary (operator, left, right) ->
      let typed = binary st scope ~expected operator left right span in
      ignore (expect ?related st span ~expected typed.type_);
      typed
  | _ ->
      let typed = infer st scope e in
      ignore (expect ?related st span ~expected typed.type_);
      typed

and apply st scope (callee : Typed.expression) arguments span =
  let declared =
    match callee.kind with
    | Global { name; _ } -> Some (name, T.short name)
    | Method { class_; name; _ } -> Some (module_of class_ ^ "." ^ name, name)
    | Operation { capability; name } ->
        Some (capability ^ "." ^ name, T.short capability ^ "." ^ name)
    | _ -> None
  in
  let parameter_note index =
    match declared with
    | Some (id, shown) ->
        signature_note st.g id
          (fun type_ -> parameter_type type_ index)
          (sprintf "%s declares this parameter type" shown)
    | None -> []
  in
  let rec go index type_ typed = function
    | [] -> (type_, List.rev typed)
    | (argument : expression) :: rest -> (
        let check_argument parameter =
          check ~related:(parameter_note index) st scope argument parameter
        in
        match T.repr type_ with
        | _ when T.erroneous type_ ->
            go (index + 1) T.Error (infer st scope argument :: typed) rest
        | T.Arrow (parameter, result) ->
            go (index + 1) result (check_argument parameter :: typed) rest
        | T.Var _ ->
            let parameter = T.fresh () and result = T.fresh () in
            T.unify type_ (T.Arrow (parameter, result));
            go (index + 1) result (check_argument parameter :: typed) rest
        | other ->
            report st.env argument.span
              (sprintf "too many arguments: %s is not a function" (T.show other));
            go (index + 1) T.Error (infer st scope argument :: typed) rest)
  in
  let type_, arguments = go 0 callee.type_ [] arguments in
  node (Typed.Apply (callee, arguments)) type_ span

and try_ st scope operand span =
  let operand = infer st scope operand in
  let pending =
    {
      operand = operand.type_;
      operand_span = operand.span;
      return = scope.return;
      yields = T.fresh ();
      try_span = span;
      returns = scope.returns;
    }
  in
  if not (resolve_try st pending ~final:false) then
    st.tries <- pending :: st.tries;
  node (Typed.Try operand) pending.yields span

(* Both operands share one type. A left operand whose type already lacks the
   class is the one error: [x + 1] with [x : a] reports [a has no Num
   instance]. When the operands disagree, or disagree with the [expected]
   type of an arithmetic result, the error goes to the operand that is out
   of line: [items + 1] against [Int] reports [items] only. *)
and binary st scope ?expected (operator : name) left right span =
  let operands class_ ?expected () =
    let left = infer st scope left in
    match instance_problem st class_ left.type_ with
    | Some message ->
        report st.env operator.span message;
        (left, infer st scope right, T.Error, None)
    | None ->
        let right = infer st scope right in
        let fits type_ (operand : Typed.expression) =
          try
            T.unify type_ operand.type_;
            true
          with T.Mismatch -> false
        in
        let type_ =
          if fits left.type_ right then (
            Option.iter
              (fun expected -> ignore (expect st span ~expected left.type_))
              expected;
            left.type_)
          else
            match expected with
            | Some expected when fits expected left ->
                ignore (expect st right.span ~expected right.type_);
                expected
            | Some expected when fits expected right ->
                ignore (expect st left.span ~expected left.type_);
                expected
            | _ ->
                ignore (expect st right.span ~expected:left.type_ right.type_);
                left.type_
        in
        (left, right, type_, Some (constrain st class_ type_ operator.span))
  in
  let method_ class_ name evidence type_ =
    let evidence = Option.value evidence ~default:(ref Typed.Unresolved) in
    node (Typed.Method { class_; name; evidence }) type_ operator.span
  in
  let arithmetic class_ name =
    let left, right, type_, evidence = operands class_ ?expected () in
    let callee = method_ class_ name evidence (arrows [ type_; type_ ] type_) in
    node
      (Typed.Apply (callee, [ left; right ]))
      (match evidence with
      | Some _ -> Option.value expected ~default:type_
      | None -> T.Error)
      span
  in
  match operator.value with
  | "+" -> arithmetic num_class "add"
  | "-" -> arithmetic num_class "subtract"
  | "*" -> arithmetic num_class "multiply"
  | "/" -> arithmetic num_class "divide"
  | "%" -> arithmetic num_class "remainder"
  | "++" -> arithmetic append_class "append"
  | ("==" | "!=") as equality ->
      let left, right, _, _ = operands eq_class () in
      node
        (if equality = "==" then Typed.Equal (left, right)
         else Typed.Not_equal (left, right))
        T.bool span
  | "<" | "<=" | ">" | ">=" ->
      let left, right, type_, evidence = operands ord_class () in
      let compare =
        method_ ord_class "compare" evidence (arrows [ type_; type_ ] T.int)
      in
      node
        (Typed.Compare { operator = operator.value; compare; left; right })
        T.bool span
  | ("and" | "or") as connective ->
      let left = check st scope left T.bool in
      let right = check st scope right T.bool in
      node
        (if connective = "and" then Typed.And (left, right)
         else Typed.Or (left, right))
        T.bool span
  | "|>" ->
      let left = infer st scope left in
      let result = T.fresh () in
      let right = check st scope right (T.Arrow (left.type_, result)) in
      node (Typed.Pipe (left, right)) result span
  | (">>" | "<<") as composition ->
      let a = T.fresh () and b = T.fresh () and c = T.fresh () in
      let forward = composition = ">>" in
      let first = T.Arrow (a, b) and second = T.Arrow (b, c) in
      let left = check st scope left (if forward then first else second) in
      let right = check st scope right (if forward then second else first) in
      node (Typed.Compose { forward; left; right }) (T.Arrow (a, c)) span
  | _ -> invalid span

and show_call st scope part =
  let part = infer st scope part in
  let evidence = constrain st show_class part.type_ part.span in
  let callee =
    node
      (Typed.Method { class_ = show_class; name = "show"; evidence })
      (T.Arrow (part.type_, T.text))
      part.span
  in
  node (Typed.Apply (callee, [ part ])) T.text part.span

and handler st scope (path : path) equations span =
  match Resolve.lookup_type st.env path.value with
  | Found { kind = Capability_kind; id; _ } ->
      let operations =
        Option.value ~default:[] (Hashtbl.find_opt st.g.capabilities id)
      in
      let groups = group_equations st.env equations in
      let defined =
        List.filter_map
          (fun (name, equations) ->
            Option.map
              (fun scheme ->
                let mapping =
                  List.map (fun v -> (v, unique v)) scheme.variables
                in
                ( name,
                  clauses st scope equations
                    ~signature:(id ^ "." ^ name)
                    (T.substitute mapping scheme.type_)
                    name ))
              (List.assoc_opt name operations))
          groups
      in
      List.iter
        (fun (name, _) ->
          if not (List.mem_assoc name groups) then
            report st.env path.span
              (sprintf "handler for %s does not define %s" (T.short id) name))
        operations;
      node
        (Typed.Handler { capability = id; operations = defined })
        (T.Con id) span
  | _ -> invalid span

(* [signature] is the id under which the signature giving [type_] is
   registered, when there is one. *)
and clauses ?signature st scope (equations : equation list) type_ name :
    Typed.clause list =
  let first = List.hd equations in
  let count = List.length first.value.parameters in
  let returns =
    match signature with
    | Some id ->
        signature_note st.g id
          (fun type_ -> nth_type type_ count)
          (sprintf "%s declares this result type" name)
    | None -> []
  in
  let rec peel type_ count =
    if count = 0 then ([], type_)
    else
      match T.repr type_ with
      | T.Arrow (argument, result) ->
          let arguments, result = peel result (count - 1) in
          (argument :: arguments, result)
      | T.Var _ ->
          let argument = T.fresh () and result = T.fresh () in
          T.unify type_ (T.Arrow (argument, result));
          peel type_ count
      | T.Error -> (List.init count (fun _ -> T.Error), T.Error)
      | _ -> raise Exit
  in
  let arguments, result =
    try peel type_ count
    with Exit ->
      let rec takes type_ =
        match T.repr type_ with
        | T.Arrow (_, result) -> 1 + takes result
        | _ -> 0
      in
      report st.env first.value.name.span
        (sprintf "%s has %s, but its type %s takes %d" name
           (plural count "parameter") (T.show type_) (takes type_));
      (List.init count (fun _ -> T.Error), T.Error)
  in
  let complete = ref true in
  let checked =
    List.map
      (fun (equation : equation) ->
        let { name = equation_name; parameters; body } = equation.value in
        name_type st equation_name.span equation_name.value type_;
        if List.length parameters <> count then (
          report st.env equation_name.span
            (sprintf "equations of %s have different numbers of parameters" name);
          complete := false;
          (None, { Typed.parameters = []; body = invalid body.span }))
        else
          let b = new_bound () in
          let patterns = List.map2 (pattern st b) parameters arguments in
          if not b.complete then complete := false;
          let body =
            check ~related:returns st
              {
                scope with
                locals = b.bindings @ scope.locals;
                return = Some result;
                returns;
              }
              body result
          in
          ( Some (equation.span, List.map snd patterns),
            { Typed.parameters = List.map fst patterns; body } ))
      equations
  in
  if !complete then
    coverage st (List.filter_map fst checked) (fun missing ->
        report st.env first.value.name.span
          (sprintf "equations of %s do not cover %s" name missing));
  List.map snd checked

and block ?related st scope statements expected span =
  let rec go scope (statements : statement list) =
    match statements with
    | [] -> ([], invalid span)
    | [ { value = Expression last; _ } ] ->
        ([], check ?related st scope last expected)
    | statement :: rest -> (
        let continue scope typed =
          let statements, last = go scope rest in
          (typed :: statements, last)
        in
        match statement.value with
        | With handlers ->
            let handlers = List.map (infer st scope) handlers in
            List.iter
              (fun (handler : Typed.expression) ->
                if
                  with_handler st handler.type_ handler.span ~final:false = None
                then st.withs <- (handler.type_, handler.span) :: st.withs)
              handlers;
            continue
              {
                scope with
                capabilities =
                  List.map
                    (fun (h : Typed.expression) -> With_handler h.type_)
                    handlers
                  @ scope.capabilities;
              }
              (Typed.With handlers)
        | Binding (p, value) ->
            let value = infer st scope value in
            let b = new_bound () in
            let typed, analysed = pattern st b p value.type_ in
            if b.complete then
              coverage st
                [ (p.span, [ analysed ]) ]
                (fun missing ->
                  report st.env p.span
                    (sprintf "binding does not cover %s; use when or try"
                       missing));
            continue
              { scope with locals = b.bindings @ scope.locals }
              (Typed.Binding (typed, value))
        | Local_equation first ->
            let name = first.value.name.value in
            let rec take equations = function
              | { value = Local_equation equation; _ } :: rest
                when equation.value.name.value = name ->
                  take (equation :: equations) rest
              | rest -> (List.rev equations, rest)
            in
            let equations, rest = take [ first ] rest in
            let type_ = T.fresh () in
            let scope = { scope with locals = (name, type_) :: scope.locals } in
            let typed =
              Typed.Local_function (name, clauses st scope equations type_ name)
            in
            let statements, last = go scope rest in
            (typed :: statements, last)
        | Expression value ->
            continue scope (Typed.Expression (check st scope value T.unit)))
  in
  let statements, last = go scope statements in
  node (Typed.Block (statements @ [ Typed.Expression last ])) expected span
