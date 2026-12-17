`voxi lsp` serves the Language Server Protocol over stdin and stdout. A
session is a script for lsp_frame, one JSON message per line with ROOT standing
for this directory; it prints each message of the server on its own line, then
what the server wrote to standard error.

  $ session() {
  >   sed "s|ROOT|$PWD|g" > script
  >   ../lsp_frame.exe voxi lsp < script > output
  >   code=$?
  >   sed "s|$PWD|ROOT|g" output
  >   return $code
  > }

The fixtures are copied, because the test sees them as read-only links.

  $ for fixture in Lib.voxi Talk.voxi app json; do cp -RL $fixture copy && rm -rf $fixture && mv copy $fixture; done; chmod -R u+w .

An editor opens Lib.voxi with an unsaved `shout`, and main.voxi with a lex, a
parse, a name and a type error. Every open file gets its diagnostics after each
change; the unknown name after "é😀 " is at UTF-16 column 19. Hover shows the
inferred type of a local and the signature of a top-level name, and definition
goes to a local binding and to `shout` in the unsaved buffer of Lib.voxi, also
with the caret just after the name. Formatting gives no edit while main.voxi
has errors, and one whole-file edit once a change fixes them. Closing Lib.voxi
drops its buffer, so main.voxi sees Lib.voxi on disk, which has no `shout`, and
`greet` leads to the file on disk.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/Lib.voxi","languageId":"voxi","version":1,"text":"-- Greetings, with a non-ASCII text: \"héllo 😀\".\ngreet : Text -> Text\ngreet name = \"héllo 😀 \" ++ name\n\nshout : Text -> Text\nshout name = greet name ++ \"!\"\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/main.voxi","languageId":"voxi","version":1,"text":"use Lib\n\ndouble : Int -> Int\ndouble n =\n  twice = n + n\n  twice + missing\n\nlabel : Text -> Text\nlabel name = \"é😀 {nope}\" ++ Lib.shout name\n\nbad : Int\nbad = \"text\" $\n\nbroken = = 1\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":5,"character":3}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":8,"character":32}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":3,"character":1}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":5,"character":3}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":8,"character":32}}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":8,"character":38}}}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/formatting","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"options":{"tabSize":2,"insertSpaces":true}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.voxi","version":2},"contentChanges":[{"text":"use Lib\n\nlabel : Text -> Text\nlabel name = Lib.greet (Lib.shout   name)\n"}]}}
  > {"jsonrpc":"2.0","id":9,"method":"textDocument/formatting","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"options":{"tabSize":2,"insertSpaces":true}}}
  > {"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":"file://ROOT/Lib.voxi"}}}
  > {"jsonrpc":"2.0","id":10,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":3,"character":17}}}
  > {"jsonrpc":"2.0","id":11,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/Lib.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/Lib.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/main.voxi","diagnostics":[{"range":{"start":{"line":5,"character":10},"end":{"line":5,"character":17}},"severity":1,"source":"voxi","message":"unknown name missing"},{"range":{"start":{"line":8,"character":19},"end":{"line":8,"character":23}},"severity":1,"source":"voxi","message":"unknown name nope"},{"range":{"start":{"line":11,"character":6},"end":{"line":11,"character":12}},"severity":1,"source":"voxi","message":"expected Int, found Text"},{"range":{"start":{"line":11,"character":13},"end":{"line":11,"character":14}},"severity":1,"source":"voxi","message":"unexpected character"},{"range":{"start":{"line":13,"character":9},"end":{"line":13,"character":10}},"severity":1,"source":"voxi","message":"expected an expression, found '='"}]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```voxi\ntwice : Int\n```"},"range":{"start":{"line":5,"character":2},"end":{"line":5,"character":7}}}}
  {"jsonrpc":"2.0","id":3,"result":{"contents":{"kind":"markdown","value":"```voxi\nshout : Text -> Text\n```"},"range":{"start":{"line":8,"character":29},"end":{"line":8,"character":38}}}}
  {"jsonrpc":"2.0","id":4,"result":{"contents":{"kind":"markdown","value":"```voxi\ndouble : Int -> Int\n```"}}}
  {"jsonrpc":"2.0","id":5,"result":{"uri":"file://ROOT/main.voxi","range":{"start":{"line":4,"character":2},"end":{"line":4,"character":7}}}}
  {"jsonrpc":"2.0","id":6,"result":{"uri":"file://ROOT/Lib.voxi","range":{"start":{"line":4,"character":0},"end":{"line":4,"character":5}}}}
  {"jsonrpc":"2.0","id":7,"result":{"uri":"file://ROOT/Lib.voxi","range":{"start":{"line":4,"character":0},"end":{"line":4,"character":5}}}}
  {"jsonrpc":"2.0","id":8,"result":[]}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/Lib.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/main.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","id":9,"result":[{"range":{"start":{"line":0,"character":0},"end":{"line":4,"character":0}},"newText":"use Lib\n\nlabel : Text -> Text\nlabel name = Lib.greet (Lib.shout name)\n"}]}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/Lib.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/main.voxi","diagnostics":[{"range":{"start":{"line":3,"character":24},"end":{"line":3,"character":33}},"severity":1,"source":"voxi","message":"unknown name Lib.shout"}]}}
  {"jsonrpc":"2.0","id":10,"result":{"uri":"file://ROOT/Lib.voxi","range":{"start":{"line":1,"character":0},"end":{"line":1,"character":5}}}}
  {"jsonrpc":"2.0","id":11,"result":null}

A malformed message, a message that is not a request, an unknown method or bad
parameters each get an error, and the server keeps going. A Content-Length that
is not plain decimal digits, or above 64 MiB, is refused without reading the
body: reading resumes at the next Content-Length header, so the `shutdown` in
the first refused body is never handled. Requests before `initialize` and after
`shutdown` are refused, and notifications are never answered: a bad one is
only logged. A document that is not open has no hover. Bytes that are not
UTF-8 come back as U+FFFD. The end of the input after `shutdown` exits with
status 0.

  $ { cat <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"textDocument/hover","params":{}}
  > {"jsonrpc":"2.0","id":2,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","id":3,"method":
  > HEADER-ONLY Content-Type: application/vscode-jsonrpc
  > [1,2,3]
  > LENGTH abc {"jsonrpc":"2.0","id":9,"method":"shutdown"}
  > LENGTH 0x2 {}
  > LENGTH 99999999999999 {}
  > {"jsonrpc":"2.0","id":4,"method":"workspace/symbol","params":{"query":""}}
  > {"jsonrpc":"2.0","method":"$/unknownNotification","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"untitled:1","text":""}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///a%zz.voxi","text":""}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":-1,"character":0}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":0,"character":0}}}
  > JSON
  > printf '{"jsonrpc":"2.0","id":"\377","method":"workspace/symbol"}\n'
  > cat <<'JSON'
  > {"jsonrpc":"2.0","id":7,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/hover","params":{}}
  > JSON
  > } | session
  {"jsonrpc":"2.0","id":1,"error":{"code":-32002,"message":"the server is not initialized"}}
  {"jsonrpc":"2.0","id":2,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"unexpected character at offset 33"}}
  {"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"missing Content-Length header"}}
  {"jsonrpc":"2.0","id":null,"error":{"code":-32600,"message":"not a request or notification"}}
  {"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"invalid Content-Length abc"}}
  {"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"invalid Content-Length 0x2"}}
  {"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"message larger than 64 MiB"}}
  {"jsonrpc":"2.0","id":4,"error":{"code":-32601,"message":"unknown method workspace/symbol"}}
  {"jsonrpc":"2.0","id":5,"error":{"code":-32602,"message":"line is not a natural number"}}
  {"jsonrpc":"2.0","id":6,"result":null}
  {"jsonrpc":"2.0","id":"�","error":{"code":-32601,"message":"unknown method workspace/symbol"}}
  {"jsonrpc":"2.0","id":7,"result":null}
  {"jsonrpc":"2.0","id":8,"error":{"code":-32600,"message":"the server is shut down"}}
  stderr: voxi lsp: textDocument/didChange: missing field textDocument
  stderr: voxi lsp: textDocument/didOpen: not a file URI: untitled:1
  stderr: voxi lsp: textDocument/didOpen: bad escape in URI: file:///a%zz.voxi

Exit without shutdown, or the end of the input, exits with status 1.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  [1]

  $ session < /dev/null
  [1]

Hover and definition reach class methods and capability operations. A module
of the standard library has its signature but no definition, since it has no
file on disk. A buffer that was never saved can be imported, and URIs are
percent-coded both ways.

  $ mkdir "dé jà" && cp Lib.voxi Talk.voxi "dé jà"
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Fresh.voxi","text":"fresh : Int\nfresh = 1\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi","text":"use Console, Fresh, Lib, Talk\n\nspeak : Talk.Log => Text -> ()\nspeak text = Talk.Log.write (Lib.greet text)\n\nname : Talk.Describe a => a -> Text\nname value = Talk.describe value\n\ntotal : Int\ntotal = Fresh.fresh + 1\n\nshout : Console => Text -> ()\nshout text = Console.print text\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi"},"position":{"line":3,"character":20}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi"},"position":{"line":3,"character":20}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi"},"position":{"line":6,"character":20}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi"},"position":{"line":6,"character":20}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi"},"position":{"line":9,"character":10}}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi"},"position":{"line":9,"character":10}}}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi"},"position":{"line":12,"character":20}}}
  > {"jsonrpc":"2.0","id":9,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi"},"position":{"line":12,"character":20}}}
  > {"jsonrpc":"2.0","id":20,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Fresh.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Fresh.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```voxi\nwrite : Text -> ()\n```"},"range":{"start":{"line":3,"character":13},"end":{"line":3,"character":27}}}}
  {"jsonrpc":"2.0","id":3,"result":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Talk.voxi","range":{"start":{"line":4,"character":2},"end":{"line":4,"character":7}}}}
  {"jsonrpc":"2.0","id":4,"result":{"contents":{"kind":"markdown","value":"```voxi\ndescribe : a -> Text\n```"},"range":{"start":{"line":6,"character":13},"end":{"line":6,"character":26}}}}
  {"jsonrpc":"2.0","id":5,"result":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Talk.voxi","range":{"start":{"line":1,"character":2},"end":{"line":1,"character":10}}}}
  {"jsonrpc":"2.0","id":6,"result":{"contents":{"kind":"markdown","value":"```voxi\nfresh : Int\n```"},"range":{"start":{"line":9,"character":8},"end":{"line":9,"character":19}}}}
  {"jsonrpc":"2.0","id":7,"result":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Fresh.voxi","range":{"start":{"line":0,"character":0},"end":{"line":0,"character":5}}}}
  {"jsonrpc":"2.0","id":8,"result":{"contents":{"kind":"markdown","value":"```voxi\nprint : Text -> ()\n```"},"range":{"start":{"line":12,"character":13},"end":{"line":12,"character":26}}}}
  {"jsonrpc":"2.0","id":9,"result":null}
  {"jsonrpc":"2.0","id":20,"result":null}

app requires Json by the path "../json". The open buffer of json/Json.voxi
comes before the file on disk, and definition leads to it, not to a path
through "..". A manifest that does not parse becomes a diagnostic at the start
of the file; the packages are resolved again only when voxi.pkg or voxi.lock
change.

  $ cp app/voxi.pkg manifest
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/app/main.voxi","text":"use Json\n\nfirst : Text -> Text\nfirst text = Json.read text\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/json/Json.voxi","text":"read : Text -> Int\nread _text = 1\n"}}}
  > AWAIT 4
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/app/main.voxi"},"position":{"line":3,"character":18}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/app/main.voxi"},"position":{"line":3,"character":18}}}
  > AWAIT 2
  > SHELL echo "require" >> app/voxi.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/app/main.voxi","version":2},"contentChanges":[{"text":"use Json\n\nfirst : Text -> Int\nfirst text = Json.read text\n"}]}}
  > AWAIT 2
  > SHELL cp manifest app/voxi.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/app/main.voxi","version":3},"contentChanges":[{"text":"use Json\n\nfirst : Text -> Int\nfirst text = Json.read text\n"}]}}
  > {"jsonrpc":"2.0","id":4,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/app/main.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/app/main.voxi","diagnostics":[{"range":{"start":{"line":3,"character":13},"end":{"line":3,"character":27}},"severity":1,"source":"voxi","message":"expected Text, found Int"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/json/Json.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```voxi\nread : Text -> Int\n```"},"range":{"start":{"line":3,"character":13},"end":{"line":3,"character":22}}}}
  {"jsonrpc":"2.0","id":3,"result":{"uri":"file://ROOT/json/Json.voxi","range":{"start":{"line":0,"character":0},"end":{"line":0,"character":4}}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/app/main.voxi","diagnostics":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"severity":1,"source":"voxi","message":"ROOT/app/voxi.pkg:3:1: expected package or require"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/json/Json.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/app/main.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/json/Json.voxi","diagnostics":[]}}
  {"jsonrpc":"2.0","id":4,"result":null}
