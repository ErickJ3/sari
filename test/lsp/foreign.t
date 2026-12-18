An unsaved provider in the editor has user origin.

  $ sed "s|ROOT|$PWD|g" > script <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/std/host/Host.sari","text":"foreign capability FileIO\n  read : Text -> Bytes = \"sr_host_read\"\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  $ ./lsp_frame.exe sari lsp < script | grep publishDiagnostics | sed "s|$PWD|ROOT|g"
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/std/host/Host.sari","diagnostics":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":7}},"severity":1,"source":"sari","message":"foreign declarations are only allowed in the bundled standard library"}]}}
