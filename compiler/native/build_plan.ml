type t = {
  main : string * string list;
  preamble : string;
  config : string;
  header : string list;
  owner : string list;
  separator : string;
  flags : string list;
  unit_flags : string list;
  libraries : string list;
}

let create ~debug ~main =
  let _, handlers = main in
  let uses name = List.mem name handlers in
  let http = uses "Net.Net" || uses "Fetch.Fetch" in
  let process = uses "Process.Process" in
  let raw =
    List.filter_map
      (fun capability ->
        Option.map
          (fun (entry : Host.entry) -> entry.raw)
          (List.assoc_opt capability Host.entries))
      handlers
  in
  let files = Foreign.native_adapters Host.adapters ~raw in
  let adapters =
    List.map (fun file -> List.assoc file Runtime_source.host) files
  in
  let types =
    List.concat_map (fun file -> List.assoc file Host.types) files
    |> List.fold_left
         (fun kept (name, code) ->
           if List.mem_assoc name kept then kept else kept @ [ (name, code) ])
         []
    |> List.map snd
  in
  let select enabled pieces = if enabled then pieces else [] in
  let curl = "-lcurl" in
  let preamble =
    String.concat ""
      (select http
         [ Printf.sprintf "/* Uses libcurl for Net: link with %s. */\n" curl ]
      @ [
          "#define _DEFAULT_SOURCE 1\n#define _DARWIN_C_SOURCE 1\n";
          "#define _POSIX_C_SOURCE 200809L\n";
        ]
      @ select http [ "#define SR_NET 1\n" ]
      @ select debug [ "#define SR_DEBUG 1\n" ])
  in
  let open Runtime_source in
  let header =
    [ value_c; memory_c; call_c; int_c; float_c; Foreign.abi ]
    @ types @ adapters @ [ equal_c; primitives_h ]
    @ select process [ process_handler_h ]
    @ [ stdin_h; "\n" ]
    @ select http [ net_h; "\n" ]
    @ [ config_h ]
  in
  let owner =
    [ io_c; free_c; text_c; list_c; bytes_c ]
    @ select process [ process_c ]
    @ [ handlers_c; "\n" ]
    @ select process [ process_handler_c; "\n" ]
    @ [ stdin_c; "\n"; eq_dictionary_c; main_c ]
    @ select http [ http_c; net_c ]
  in
  let unit_flags = [ "-pthread" ] in
  {
    main;
    preamble;
    config = (if process then "sr_config" else "sr_config_no_process");
    header;
    owner;
    separator = (if http then "\n" else "");
    flags =
      [
        (if debug then "-O1" else "-O2"); "-std=c11"; "-ffp-contract=off"; "-w";
      ];
    unit_flags;
    libraries = [ "-lm" ] @ unit_flags @ select http [ curl ];
  }
