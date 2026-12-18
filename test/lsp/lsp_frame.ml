(* Runs a scripted LSP session against COMMAND and prints each message of the
   server on its own line, then its standard error, and exits with its status.

     lsp_frame COMMAND ARGS...

   Each line of the script on stdin is one of:

     {...}                 a message, framed with its Content-Length
     LENGTH <value> <body> <body> framed with a Content-Length of <value>
     HEADER-ONLY <header>  a header block with no body
     SHELL <command>       runs <command>, between two messages
     AWAIT <n>             waits for the next <n> messages of the server
     SYNC                  sends a request the server does not know and waits
                           for its error, which is not printed, so the server
                           has handled every message before it *)

let read_body input =
  let prefix = "Content-Length: " in
  match In_channel.input_line input with
  | None -> None
  | Some header -> (
      let length =
        if
          String.starts_with ~prefix header
          && String.ends_with ~suffix:"\r" header
        then
          int_of_string_opt
            (String.sub header (String.length prefix)
               (String.length header - String.length prefix - 1))
        else None
      in
      match (length, In_channel.input_line input) with
      | Some length, Some "\r" -> Some (really_input_string input length)
      | _ ->
          print_endline ("bad frame: " ^ String.escaped header);
          exit 1)

let read_message input = Option.map print_endline (read_body input)
let sync = {|{"jsonrpc":"2.0","id":"lsp_frame sync","method":"lsp_frame/sync"}|}

let rec await_sync input =
  match read_body input with
  | None -> ()
  | Some body
    when String.starts_with ~prefix:{|{"jsonrpc":"2.0","id":"lsp_frame sync"|}
           body ->
      ()
  | Some body ->
      print_endline body;
      await_sync input

let () =
  let command = Array.sub Sys.argv 1 (Array.length Sys.argv - 1) in
  let output, input, errors =
    Unix.open_process_args_full command.(0) command (Unix.environment ())
  in
  set_binary_mode_out input true;
  set_binary_mode_in output true;
  let send text =
    output_string input text;
    flush input
  in
  let rest line word =
    String.sub line
      (String.length word + 1)
      (String.length line - String.length word - 1)
  in
  In_channel.input_lines stdin
  |> List.iter (fun line ->
      match String.split_on_char ' ' line with
      | [ "" ] -> ()
      | "HEADER-ONLY" :: _ -> send (rest line "HEADER-ONLY" ^ "\r\n\r\n")
      | "LENGTH" :: value :: _ ->
          let body = rest line ("LENGTH " ^ value) in
          send (Printf.sprintf "Content-Length: %s\r\n\r\n%s" value body)
      | "SHELL" :: _ -> ignore (Sys.command (rest line "SHELL"))
      | [ "SYNC" ] ->
          send
            (Printf.sprintf "Content-Length: %d\r\n\r\n%s" (String.length sync)
               sync);
          await_sync output
      | [ "AWAIT"; count ] ->
          for _ = 1 to int_of_string count do
            ignore (read_message output)
          done
      | _ ->
          send
            (Printf.sprintf "Content-Length: %d\r\n\r\n%s" (String.length line)
               line));
  close_out input;
  while read_message output <> None do () done;
  In_channel.input_lines errors
  |> List.iter (fun line -> print_endline ("stderr: " ^ line));
  match Unix.close_process_full (output, input, errors) with
  | WEXITED code -> exit code
  | WSIGNALED _ | WSTOPPED _ -> exit 128
