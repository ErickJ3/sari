With VOXI_LSP_DEBUG set, `voxi lsp` writes to standard error which open
documents each change rechecked, then checks every open document afresh and
reports any whose published diagnostics differ; no such report appears below.

  $ session() {
  >   sed "s|ROOT|$PWD|g" > script
  >   VOXI_LSP_DEBUG=1 ../lsp_frame.exe voxi lsp < script > output
  >   code=$?
  >   sed "s|$PWD|ROOT|g" output
  >   return $code
  > }

The package holds only its manifest: A imports B, C is unrelated, and every
module lives in an editor buffer. A is checked alone first and misses B; opening
a buffer for B rechecks A, which now finds it. Opening C checks only C. An edit
to B rechecks B and A and leaves C alone; an edit to C rechecks only C. C then
imports D, missing: once D.voxi appears on disk, the next edit, to B, rechecks
C too. A change to the manifest rechecks every document. Closing B rechecks A,
which no longer finds it.

  $ mkdir pkg && echo "package Pkg" > pkg/voxi.pkg
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/pkg/A.voxi","text":"use B\n\nnext : Int\nnext = B.size + 1\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/pkg/B.voxi","text":"size : Int\nsize = 2\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/pkg/C.voxi","text":"alone : Int\nalone = 3\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/pkg/B.voxi","version":2},"contentChanges":[{"text":"size : Text\nsize = \"two\"\n"}]}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/pkg/C.voxi","version":2},"contentChanges":[{"text":"use D\n\nalone : Int\nalone = D.three\n"}]}}
  > SYNC
  > SHELL printf 'three : Int\nthree = 3\n' > pkg/D.voxi
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/pkg/B.voxi","version":3},"contentChanges":[{"text":"size : Int\nsize = 2\n"}]}}
  > SYNC
  > SHELL echo "package Pkg " > pkg/voxi.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/pkg/C.voxi","version":3},"contentChanges":[{"text":"use D\n\nalone : Int\nalone = D.three + 0\n"}]}}
  > {"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":"file://ROOT/pkg/B.voxi"}}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.voxi","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"voxi","message":"unknown module B"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/C.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.voxi","diagnostics":[{"range":{"start":{"line":3,"character":14},"end":{"line":3,"character":15}},"severity":1,"source":"voxi","message":"Text has no Num instance"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/C.voxi","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"voxi","message":"unknown module D"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/C.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/C.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/pkg/A.voxi","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"voxi","message":"unknown module B"}]}}
  {"jsonrpc":"2.0","id":2,"result":null}
  stderr: voxi lsp: rechecked 1 of 1: file://ROOT/pkg/A.voxi
  stderr: voxi lsp: rechecked 2 of 2: file://ROOT/pkg/A.voxi file://ROOT/pkg/B.voxi
  stderr: voxi lsp: rechecked 1 of 3: file://ROOT/pkg/C.voxi
  stderr: voxi lsp: rechecked 2 of 3: file://ROOT/pkg/A.voxi file://ROOT/pkg/B.voxi
  stderr: voxi lsp: rechecked 1 of 3: file://ROOT/pkg/C.voxi
  stderr: voxi lsp: rechecked 3 of 3: file://ROOT/pkg/A.voxi file://ROOT/pkg/B.voxi file://ROOT/pkg/C.voxi
  stderr: voxi lsp: rechecked 3 of 3: file://ROOT/pkg/A.voxi file://ROOT/pkg/B.voxi file://ROOT/pkg/C.voxi
  stderr: voxi lsp: rechecked 1 of 2: file://ROOT/pkg/A.voxi

A file on disk can change without a new size or modification time: D.voxi is
replaced by a file of the same size given the old modification time, and the
next edit, to B, rechecks C, which now misses D.three. A link can be pointed at
another file: L.voxi leads to first.voxi, then to second.voxi, and the next edit
rechecks C again, which now misses L.value. A document can move to another
package: once loose/voxi.pkg appears, or goes away, the next edit to E.voxi
rechecks every document.

  $ mkdir two loose && echo "package Two" > two/voxi.pkg
  $ printf 'three : Int\nthree = 3\n' > two/D.voxi
  $ printf 'value : Int\nvalue = 1\n' > two/first.voxi
  $ printf 'other : Int\nother = 2\n' > two/second.voxi
  $ ln -s first.voxi two/L.voxi
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/two/B.voxi","text":"b : Int\nb = 1\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/two/C.voxi","text":"use D, L\n\nsum : Int\nsum = D.three + L.value\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/loose/E.voxi","text":"e : Int\ne = 1\n"}}}
  > SYNC
  > SHELL printf 'thre_ : Int\nthre_ = 3\n' > two/D.tmp && touch -r two/D.voxi two/D.tmp && mv two/D.tmp two/D.voxi
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/two/B.voxi","version":2},"contentChanges":[{"text":"b : Int\nb = 2\n"}]}}
  > SYNC
  > SHELL rm two/L.voxi && ln -s second.voxi two/L.voxi
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/two/B.voxi","version":3},"contentChanges":[{"text":"b : Int\nb = 3\n"}]}}
  > SYNC
  > SHELL echo "package Loose" > loose/voxi.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/loose/E.voxi","version":2},"contentChanges":[{"text":"e : Int\ne = 2\n"}]}}
  > SYNC
  > SHELL rm loose/voxi.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/loose/E.voxi","version":3},"contentChanges":[{"text":"e : Int\ne = 3\n"}]}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/loose/E.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.voxi","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"voxi","message":"unused import D"},{"range":{"start":{"line":3,"character":6},"end":{"line":3,"character":13}},"severity":1,"source":"voxi","message":"unknown name D.three"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.voxi","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"voxi","message":"unused import D"},{"range":{"start":{"line":0,"character":7},"end":{"line":0,"character":8}},"severity":1,"source":"voxi","message":"unused import L"},{"range":{"start":{"line":3,"character":6},"end":{"line":3,"character":13}},"severity":1,"source":"voxi","message":"unknown name D.three"},{"range":{"start":{"line":3,"character":16},"end":{"line":3,"character":23}},"severity":1,"source":"voxi","message":"unknown name L.value"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/loose/E.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.voxi","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"voxi","message":"unused import D"},{"range":{"start":{"line":0,"character":7},"end":{"line":0,"character":8}},"severity":1,"source":"voxi","message":"unused import L"},{"range":{"start":{"line":3,"character":6},"end":{"line":3,"character":13}},"severity":1,"source":"voxi","message":"unknown name D.three"},{"range":{"start":{"line":3,"character":16},"end":{"line":3,"character":23}},"severity":1,"source":"voxi","message":"unknown name L.value"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/loose/E.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/B.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/two/C.voxi","diagnostics":[{"range":{"start":{"line":0,"character":4},"end":{"line":0,"character":5}},"severity":1,"source":"voxi","message":"unused import D"},{"range":{"start":{"line":0,"character":7},"end":{"line":0,"character":8}},"severity":1,"source":"voxi","message":"unused import L"},{"range":{"start":{"line":3,"character":6},"end":{"line":3,"character":13}},"severity":1,"source":"voxi","message":"unknown name D.three"},{"range":{"start":{"line":3,"character":16},"end":{"line":3,"character":23}},"severity":1,"source":"voxi","message":"unknown name L.value"}]}}
  {"jsonrpc":"2.0","id":2,"result":null}
  stderr: voxi lsp: rechecked 1 of 1: file://ROOT/two/B.voxi
  stderr: voxi lsp: rechecked 1 of 2: file://ROOT/two/C.voxi
  stderr: voxi lsp: rechecked 1 of 3: file://ROOT/loose/E.voxi
  stderr: voxi lsp: rechecked 2 of 3: file://ROOT/two/B.voxi file://ROOT/two/C.voxi
  stderr: voxi lsp: rechecked 2 of 3: file://ROOT/two/B.voxi file://ROOT/two/C.voxi
  stderr: voxi lsp: rechecked 3 of 3: file://ROOT/loose/E.voxi file://ROOT/two/B.voxi file://ROOT/two/C.voxi
  stderr: voxi lsp: rechecked 3 of 3: file://ROOT/loose/E.voxi file://ROOT/two/B.voxi file://ROOT/two/C.voxi
