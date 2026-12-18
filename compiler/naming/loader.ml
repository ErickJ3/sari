open Ast
open Interface

type root =
  | File of (string * string)
  | Provider of string * string
  | Std of string

let std_directory = "<std>"

(* Matched against the directory listing, not with Sys.file_exists, because a
   case-insensitive file system would let Main.sari answer for main.sari. *)
let entry directory name =
  try Array.mem name (Sys.readdir directory) with Sys_error _ -> false

(* lstat on directories, so a symbolic link never leads module lookup out of a
   package root. A module file may be a link: build sandboxes link them. *)
let entry_of_kind stat kind directory name =
  entry directory name
  &&
    try (stat (Filename.concat directory name)).Unix.st_kind = kind
    with Unix.Unix_error _ -> false

(* A module file of a package may be a link, but not to a file outside the
   package root. *)
let inside root path =
  try
    String.starts_with
      ~prefix:(Unix.realpath root ^ Filename.dir_sep)
      (Unix.realpath path)
  with Unix.Unix_error _ -> false

(* One key per file, however a path to it is spelled: the real path of the
   deepest part that exists, so a file not saved yet keeps its key once it is. *)
let rec canonical path =
  match Unix.realpath path with
  | real -> real
  | exception Unix.Unix_error _ ->
      let parent = Filename.dirname path in
      if parent = path then path
      else Filename.concat (canonical parent) (Filename.basename path)

let cycle_prefix = "import cycle: "

(* The modules of the cycle a message names, each once, starting at the least
   name, so the same cycle reached from any of its modules gives one list. *)
let cycle message =
  match String.starts_with ~prefix:cycle_prefix message with
  | false -> None
  | true ->
      let length = String.length cycle_prefix in
      let names =
        String.sub message length (String.length message - length)
        |> String.split_on_char ' '
        |> List.filter (( <> ) "->")
        |> List.tl
      in
      let least = List.fold_left min (List.hd names) names in
      let rec rotate = function
        | name :: rest when name <> least -> rotate (rest @ [ name ])
        | names -> names
      in
      Some (rotate names)

let load ~std ~packages ~buffer ~root:root_directory roots =
  let under root relative =
    if root = Filename.current_dir_name then relative
    else Filename.concat root relative
  in
  let rec user_file directory = function
    | [] -> false
    | [ last ] -> entry_of_kind Unix.stat Unix.S_REG directory (last ^ ".sari")
    | segment :: rest ->
        entry_of_kind Unix.lstat Unix.S_DIR directory segment
        && user_file (Filename.concat directory segment) rest
  in
  let loaded = Hashtbl.create 16 and order = ref [] in
  let package_roots = Hashtbl.create 16 in
  let prelude_types = ref [] in
  let std_module name = List.mem_assoc name std in
  let rec load_module ~key ~name ~path ~origin ?(root = root_directory) source =
    Hashtbl.replace package_roots path root;
    let file, errors = Parser.parse ~path source in
    let module_ =
      {
        name;
        path;
        source;
        file;
        origin;
        errors = ref (List.rev errors);
        local_uses = ref [];
        interface =
          {
            owner = name;
            values = Hashtbl.create 16;
            constructors = Hashtbl.create 16;
            types = Hashtbl.create 16;
            fields = Hashtbl.create 16;
          };
        imports = [];
        std_imports = [];
      }
    in
    Hashtbl.add loaded key module_;
    order := module_ :: !order;
    module_.imports <-
      List.map
        (fun import -> (import, resolve_import module_ import))
        file.imports;
    module_.std_imports <-
      List.map
        (fun module_name ->
          let import = { module_name; alias = None } in
          (import, resolve_import module_ import))
        (Std_names.named ~is_std:std_module ~prelude_types:!prelude_types file);
    module_
  and resolve_import importer { module_name; _ } =
    let name = dotted module_name.value in
    let relative = String.concat "/" module_name.value ^ ".sari" in
    let importer_root = Hashtbl.find package_roots importer.path in
    let root =
      if importer.origin <> User then importer_root
      else
        Option.value ~default:importer_root
          (List.assoc_opt (List.hd module_name.value) (packages importer_root))
    in
    let user_path = under root relative in
    let buffered = if importer.origin <> User then None else buffer user_path in
    let user_file =
      importer.origin = User
      && (buffered <> None
         || user_file root module_name.value
            && (root = root_directory || inside root user_path))
    in
    let target =
      match List.assoc_opt name std with
      | Some source ->
          if user_file then
            error importer module_name.span (name ^ " is a standard module");
          Ok
            ( "std:" ^ name,
              Filename.concat std_directory relative,
              Standard,
              source )
      | None when user_file -> (
          let key = "file:" ^ canonical user_path in
          match buffered with
          | Some source -> Ok (key, user_path, User, source)
          | None -> (
              try
                Ok
                  ( key,
                    user_path,
                    User,
                    In_channel.with_open_bin user_path In_channel.input_all )
              with Sys_error message -> Error message))
      | None -> Error ("unknown module " ^ name)
    in
    match target with
    | Error message ->
        error importer module_name.span message;
        None
    | Ok (key, path, origin, source) -> (
        match Hashtbl.find_opt loaded key with
        | Some module_ -> Some module_
        | None -> Some (load_module ~key ~name ~path ~origin ~root source))
  in
  let prelude =
    load_module ~key:"std:Prelude" ~name:"Prelude"
      ~path:(Filename.concat std_directory "Prelude.sari")
      ~origin:Standard (List.assoc "Prelude" std)
  in
  prelude_types := Std_names.type_level_names prelude.file;
  let load_root (root_path, root_source) =
    let file_directory = Filename.dirname root_path in
    let root_name =
      let file_name = Filename.remove_extension (Filename.basename root_path) in
      let under_root =
        let root = canonical root_directory ^ Filename.dir_sep in
        let directory = canonical file_directory ^ Filename.dir_sep in
        if String.starts_with ~prefix:root directory then
          String.sub directory (String.length root)
            (String.length directory - String.length root)
          |> String.split_on_char '/'
          |> List.filter (( <> ) "")
        else []
      in
      String.concat "." (under_root @ [ file_name ])
    in
    let root_file =
      let given = Filename.basename root_path in
      let same_letters name =
        String.lowercase_ascii name = String.lowercase_ascii given
      in
      if entry file_directory given then given
      else
        match
          Array.find_opt same_letters
            (try Sys.readdir file_directory with Sys_error _ -> [||])
        with
        | Some on_disk -> on_disk
        | None -> given
    in
    let key = "file:" ^ canonical (under file_directory root_file) in
    match Hashtbl.find_opt loaded key with
    | Some module_ -> module_
    | None ->
        let root =
          load_module ~key ~name:root_name ~path:root_path ~origin:User
            root_source
        in
        if List.mem_assoc root_name std then
          error root { start = 0; stop = 0 }
            (root_name ^ " is a standard module");
        root
  in
  let roots =
    List.map
      (function
        | File file -> load_root file
        | Provider (name, source) ->
            load_module ~key:("host:" ^ name) ~name:("<host>." ^ name)
              ~path:("<std>/host/" ^ name ^ ".sari")
              ~origin:Private source
        | Std name -> (
            let key = "std:" ^ name in
            match Hashtbl.find_opt loaded key with
            | Some module_ -> module_
            | None ->
                load_module ~key ~name
                  ~path:
                    (Filename.concat std_directory
                       (String.concat "/" (String.split_on_char '.' name)
                       ^ ".sari"))
                  ~origin:Standard (List.assoc name std)))
      roots
  in
  (* The cycles each root would find walking its imports alone, each kept
     from the first root that finds it, at the import that closes it. *)
  let cycles = Hashtbl.create 4 in
  let walk root =
    let visited = Hashtbl.create 16 in
    let rec visit stack module_ =
      Hashtbl.replace visited module_.path ();
      let stack = module_ :: stack in
      List.iter
        (fun ({ module_name; _ }, target) ->
          match target with
          | Some target when List.memq target stack ->
              let rec closing = function
                | stacked :: rest when stacked != target ->
                    stacked.name :: closing rest
                | stacked :: _ -> [ stacked.name ]
                | [] -> []
              in
              let message =
                cycle_prefix
                ^ String.concat " -> "
                    (List.rev (closing stack) @ [ dotted module_name.value ])
              in
              let ring = Option.get (cycle message) in
              if not (Hashtbl.mem cycles ring) then begin
                Hashtbl.add cycles ring ();
                error module_ module_name.span message
              end
          | Some target when not (Hashtbl.mem visited target.path) ->
              visit stack target
          | _ -> ())
        (module_.imports @ module_.std_imports)
    in
    visit [] prelude;
    visit [] root
  in
  List.iter walk roots;
  let others =
    List.filter (fun m -> not (List.memq m roots)) (List.rev !order)
  in
  (prelude, roots @ others)
