With SARI_LSP_DEBUG set, `sari lsp` writes to standard error which open
documents each change rechecked, then checks every open document afresh and
reports any whose published diagnostics differ; no such report appears below.

  $ session() {
  >   sed "s|ROOT|$PWD|g" > script
  >   SARI_LSP_DEBUG=1 ../lsp_frame.exe sari lsp < script > output
  >   code=$?
  >   sed "s|$PWD|ROOT|g" output
  >   return $code
  > }

The package holds only its manifest: A imports B, C is unrelated, and every
module lives in an editor buffer. A is checked alone first and misses B; opening
a buffer for B rechecks A, which now finds it. Opening C checks only C. An edit
to B rechecks B and A and leaves C alone; an edit to C rechecks only C. C then
imports D, missing: once D.sari appears on disk, the next edit, to B, rechecks
C too. A change to the manifest rechecks every document. Closing B rechecks A,
which no longer finds it.

  $ mkdir pkg && echo "package Pkg" > pkg/sari.pkg
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/pkg/A.sari","text":"use B\n\nnext : Int\nnext = B.size + 1\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/pkg/B.sari","text":"size : Int\nsize = 2\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/pkg/C.sari","text":"alone : Int\nalone = 3\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/pkg/B.sari","version":2},"contentChanges":[{"text":"size : Text\nsize = \"two\"\n"}]}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/pkg/C.sari","version":2},"contentChanges":[{"text":"use D\n\nalone : Int\nalone = D.three\n"}]}}
  > SYNC
  > SHELL printf 'three : Int\nthree = 3\n' > pkg/D.sari
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/pkg/B.sari","version":3},"contentChanges":[{"text":"size : Int\nsize = 2\n"}]}}
  > SYNC
  > SHELL echo "package Pkg " > pkg/sari.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/pkg/C.sari","version":3},"contentChanges":[{"text":"use D\n\nalone : Int\nalone = D.three + 0\n"}]}}
  > {"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":"file://ROOT/pkg/B.sari"}}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.sari","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"sari","message":"unknown module B"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/C.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.sari","diagnostics":[{"range":{"start":{"line":3,"character":14},"end":{"line":3,"character":15}},"severity":1,"source":"sari","message":"Text has no Num instance"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/C.sari","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"sari","message":"unknown module D"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/C.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/C.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.sari","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"sari","message":"unknown module B"}]}}
  {"jsonrpc":"2.0","id":2,"result":null}
  stderr: sari lsp: rechecked 1 of 1: file://ROOT/pkg/A.sari
  stderr: sari lsp: rechecked 2 of 2: file://ROOT/pkg/A.sari file://ROOT/pkg/B.sari
  stderr: sari lsp: rechecked 1 of 3: file://ROOT/pkg/C.sari
  stderr: sari lsp: rechecked 2 of 3: file://ROOT/pkg/A.sari file://ROOT/pkg/B.sari
  stderr: sari lsp: rechecked 1 of 3: file://ROOT/pkg/C.sari
  stderr: sari lsp: rechecked 3 of 3: file://ROOT/pkg/A.sari file://ROOT/pkg/B.sari file://ROOT/pkg/C.sari
  stderr: sari lsp: rechecked 3 of 3: file://ROOT/pkg/A.sari file://ROOT/pkg/B.sari file://ROOT/pkg/C.sari
  stderr: sari lsp: rechecked 1 of 2: file://ROOT/pkg/A.sari

A file on disk can change without a new size or modification time: D.sari is
replaced by a file of the same size given the old modification time, and the
next edit, to B, rechecks C, which now misses D.three. A link can be pointed at
another file: L.sari leads to first.sari, then to second.sari, and the next edit
rechecks C again, which now misses L.value. A document can move to another
package: once loose/sari.pkg appears, or goes away, the next edit to E.sari
rechecks every document.

  $ mkdir two loose && echo "package Two" > two/sari.pkg
  $ printf 'three : Int\nthree = 3\n' > two/D.sari
  $ printf 'value : Int\nvalue = 1\n' > two/first.sari
  $ printf 'other : Int\nother = 2\n' > two/second.sari
  $ ln -s first.sari two/L.sari
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/two/B.sari","text":"b : Int\nb = 1\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/two/C.sari","text":"use D, L\n\nsum : Int\nsum = D.three + L.value\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/loose/E.sari","text":"e : Int\ne = 1\n"}}}
  > SYNC
  > SHELL printf 'thre_ : Int\nthre_ = 3\n' > two/D.tmp && touch -r two/D.sari two/D.tmp && mv two/D.tmp two/D.sari
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/two/B.sari","version":2},"contentChanges":[{"text":"b : Int\nb = 2\n"}]}}
  > SYNC
  > SHELL rm two/L.sari && ln -s second.sari two/L.sari
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/two/B.sari","version":3},"contentChanges":[{"text":"b : Int\nb = 3\n"}]}}
  > SYNC
  > SHELL echo "package Loose" > loose/sari.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/loose/E.sari","version":2},"contentChanges":[{"text":"e : Int\ne = 2\n"}]}}
  > SYNC
  > SHELL rm loose/sari.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/loose/E.sari","version":3},"contentChanges":[{"text":"e : Int\ne = 3\n"}]}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/loose/E.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.sari","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"sari","message":"unused import D"},{"range":{"start":{"line":3,"character":6},"end":{"line":3,"character":13}},"severity":1,"source":"sari","message":"unknown name D.three"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.sari","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"sari","message":"unused import D"},{"range":{"start":{"line":0,"character":7},"end":{"line":0,"character":8}},"severity":1,"source":"sari","message":"unused import L"},{"range":{"start":{"line":3,"character":6},"end":{"line":3,"character":13}},"severity":1,"source":"sari","message":"unknown name D.three"},{"range":{"start":{"line":3,"character":16},"end":{"line":3,"character":23}},"severity":1,"source":"sari","message":"unknown name L.value"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/loose/E.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.sari","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"sari","message":"unused import D"},{"range":{"start":{"line":0,"character":7},"end":{"line":0,"character":8}},"severity":1,"source":"sari","message":"unused import L"},{"range":{"start":{"line":3,"character":6},"end":{"line":3,"character":13}},"severity":1,"source":"sari","message":"unknown name D.three"},{"range":{"start":{"line":3,"character":16},"end":{"line":3,"character":23}},"severity":1,"source":"sari","message":"unknown name L.value"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/loose/E.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.sari","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"sari","message":"unused import D"},{"range":{"start":{"line":0,"character":7},"end":{"line":0,"character":8}},"severity":1,"source":"sari","message":"unused import L"},{"range":{"start":{"line":3,"character":6},"end":{"line":3,"character":13}},"severity":1,"source":"sari","message":"unknown name D.three"},{"range":{"start":{"line":3,"character":16},"end":{"line":3,"character":23}},"severity":1,"source":"sari","message":"unknown name L.value"}]}}
  {"jsonrpc":"2.0","id":2,"result":null}
  stderr: sari lsp: rechecked 1 of 1: file://ROOT/two/B.sari
  stderr: sari lsp: rechecked 1 of 2: file://ROOT/two/C.sari
  stderr: sari lsp: rechecked 1 of 3: file://ROOT/loose/E.sari
  stderr: sari lsp: rechecked 2 of 3: file://ROOT/two/B.sari file://ROOT/two/C.sari
  stderr: sari lsp: rechecked 2 of 3: file://ROOT/two/B.sari file://ROOT/two/C.sari
  stderr: sari lsp: rechecked 3 of 3: file://ROOT/loose/E.sari file://ROOT/two/B.sari file://ROOT/two/C.sari
  stderr: sari lsp: rechecked 3 of 3: file://ROOT/loose/E.sari file://ROOT/two/B.sari file://ROOT/two/C.sari
