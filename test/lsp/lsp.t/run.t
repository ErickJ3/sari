`sari lsp` serves the Language Server Protocol over stdin and stdout. A
session is a script for lsp_frame, one JSON message per line with ROOT standing
for this directory; it prints each message of the server on its own line, then
what the server wrote to standard error.

  $ session() {
  >   sed "s|ROOT|$PWD|g" > script
  >   ../lsp_frame.exe sari lsp < script > output
  >   code=$?
  >   sed "s|$PWD|ROOT|g" output
  >   return $code
  > }

The fixtures are copied, because the test sees them as read-only links.

  $ for fixture in Lib.sari Talk.sari app json; do cp -RL $fixture copy && rm -rf $fixture && mv copy $fixture; done; chmod -R u+w .

An editor opens Lib.sari with an unsaved `shout`, and main.sari with a lex, a
parse, a name and a type error. A change republishes the diagnostics of the
changed file and of the open files that import it; the unknown name after "é😀 " is at UTF-16 column 19. Hover shows the
inferred type of a local, and the doc comment and signature of a top-level
name where it is used and where it is declared. Definition goes to a local binding and to
`shout` in the unsaved buffer of Lib.sari, also with the caret just after the
name. Formatting gives no edit while main.sari
has errors, and one whole-file edit once a change fixes them. Closing Lib.sari
drops its buffer, so main.sari sees Lib.sari on disk, which has no `shout`, and
`greet` leads to the file on disk.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/Lib.sari","languageId":"sari","version":1,"text":"-- Greetings, with a non-ASCII text: \"héllo 😀\".\ngreet : Text -> Text\ngreet name = \"héllo 😀 \" ++ name\n\nshout : Text -> Text\nshout name = greet name ++ \"!\"\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/main.sari","languageId":"sari","version":1,"text":"use Lib\n\ndouble : Int -> Int\ndouble n =\n  twice = n + n\n  twice + missing\n\nlabel : Text -> Text\nlabel name = \"é😀 {nope}\" ++ Lib.shout name\n\nbad : Int\nbad = \"text\" $\n\nbroken = = 1\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":5,"character":3}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":8,"character":32}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":3,"character":1}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":5,"character":3}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":8,"character":32}}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":8,"character":38}}}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/formatting","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"options":{"tabSize":2,"insertSpaces":true}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.sari","version":2},"contentChanges":[{"text":"use Lib\n\nlabel : Text -> Text\nlabel name = Lib.greet (Lib.shout   name)\n"}]}}
  > {"jsonrpc":"2.0","id":9,"method":"textDocument/formatting","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"options":{"tabSize":2,"insertSpaces":true}}}
  > {"jsonrpc":"2.0","method":"textDocument/didClose","params":{"textDocument":{"uri":"file://ROOT/Lib.sari"}}}
  > {"jsonrpc":"2.0","id":10,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":3,"character":17}}}
  > {"jsonrpc":"2.0","id":11,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/Lib.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/main.sari","diagnostics":[{"range":{"start":{"line":5,"character":10},"end":{"line":5,"character":17}},"severity":1,"source":"sari","message":"unknown name missing"},{"range":{"start":{"line":8,"character":19},"end":{"line":8,"character":23}},"severity":1,"source":"sari","message":"unknown name nope"},{"range":{"start":{"line":11,"character":6},"end":{"line":11,"character":12}},"severity":1,"source":"sari","message":"expected Int, found Text","relatedInformation":[{"location":{"uri":"file://ROOT/main.sari","range":{"start":{"line":10,"character":6},"end":{"line":10,"character":9}}},"message":"bad declares this result type"}]},{"range":{"start":{"line":11,"character":13},"end":{"line":11,"character":14}},"severity":1,"source":"sari","message":"unexpected character"},{"range":{"start":{"line":13,"character":9},"end":{"line":13,"character":10}},"severity":1,"source":"sari","message":"expected an expression, found '='"}]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```sari\ntwice : Int\n```"},"range":{"start":{"line":5,"character":2},"end":{"line":5,"character":7}}}}
  {"jsonrpc":"2.0","id":3,"result":{"contents":{"kind":"markdown","value":"```sari\nshout : Text -> Text\n```"},"range":{"start":{"line":8,"character":29},"end":{"line":8,"character":38}}}}
  {"jsonrpc":"2.0","id":4,"result":{"contents":{"kind":"markdown","value":"```sari\ndouble : Int -> Int\n```"}}}
  {"jsonrpc":"2.0","id":5,"result":{"uri":"file://ROOT/main.sari","range":{"start":{"line":4,"character":2},"end":{"line":4,"character":7}}}}
  {"jsonrpc":"2.0","id":6,"result":{"uri":"file://ROOT/Lib.sari","range":{"start":{"line":4,"character":0},"end":{"line":4,"character":5}}}}
  {"jsonrpc":"2.0","id":7,"result":{"uri":"file://ROOT/Lib.sari","range":{"start":{"line":4,"character":0},"end":{"line":4,"character":5}}}}
  {"jsonrpc":"2.0","id":8,"result":[]}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/main.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":9,"result":[{"range":{"start":{"line":0,"character":0},"end":{"line":4,"character":0}},"newText":"use Lib\n\nlabel : Text -> Text\nlabel name = Lib.greet (Lib.shout name)\n"}]}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/Lib.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/main.sari","diagnostics":[{"range":{"start":{"line":3,"character":24},"end":{"line":3,"character":33}},"severity":1,"source":"sari","message":"unknown name Lib.shout"}]}}
  {"jsonrpc":"2.0","id":10,"result":{"uri":"file://ROOT/Lib.sari","range":{"start":{"line":1,"character":0},"end":{"line":1,"character":5}}}}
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
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file:///a%zz.sari","text":""}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":-1,"character":0}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/main.sari"},"position":{"line":0,"character":0}}}
  > JSON
  > printf '{"jsonrpc":"2.0","id":"\377","method":"workspace/symbol"}\n'
  > cat <<'JSON'
  > {"jsonrpc":"2.0","id":7,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/hover","params":{}}
  > JSON
  > } | session
  {"jsonrpc":"2.0","id":1,"error":{"code":-32002,"message":"the server is not initialized"}}
  {"jsonrpc":"2.0","id":2,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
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
  stderr: sari lsp: textDocument/didChange: missing field textDocument
  stderr: sari lsp: textDocument/didOpen: not a file URI: untitled:1
  stderr: sari lsp: textDocument/didOpen: bad escape in URI: file:///a%zz.sari

Exit without shutdown, or the end of the input, exits with status 1.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  [1]

  $ session < /dev/null
  [1]

Hover and definition reach class methods and capability operations. A module
of the standard library has its signature but no definition, since it has no
file on disk. A buffer that was never saved can be imported, and URIs are
percent-coded both ways.

  $ mkdir "dé jà" && cp Lib.sari Talk.sari "dé jà"
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Fresh.sari","text":"fresh : Int\nfresh = 1\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari","text":"use Console, Fresh, Lib, Talk\n\nspeak : Talk.Log => Text -> ()\nspeak text = Talk.Log.write (Lib.greet text)\n\nname : Talk.Describe a => a -> Text\nname value = Talk.describe value\n\ntotal : Int\ntotal = Fresh.fresh + 1\n\nshout : Console => Text -> ()\nshout text = Console.print text\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari"},"position":{"line":3,"character":20}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari"},"position":{"line":3,"character":20}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari"},"position":{"line":6,"character":20}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari"},"position":{"line":6,"character":20}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari"},"position":{"line":9,"character":10}}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari"},"position":{"line":9,"character":10}}}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari"},"position":{"line":12,"character":20}}}
  > {"jsonrpc":"2.0","id":9,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari"},"position":{"line":12,"character":20}}}
  > {"jsonrpc":"2.0","id":20,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Fresh.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/main.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```sari\nwrite : Text -> ()\n```"},"range":{"start":{"line":3,"character":13},"end":{"line":3,"character":27}}}}
  {"jsonrpc":"2.0","id":3,"result":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Talk.sari","range":{"start":{"line":4,"character":2},"end":{"line":4,"character":7}}}}
  {"jsonrpc":"2.0","id":4,"result":{"contents":{"kind":"markdown","value":"```sari\ndescribe : a -> Text\n```"},"range":{"start":{"line":6,"character":13},"end":{"line":6,"character":26}}}}
  {"jsonrpc":"2.0","id":5,"result":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Talk.sari","range":{"start":{"line":1,"character":2},"end":{"line":1,"character":10}}}}
  {"jsonrpc":"2.0","id":6,"result":{"contents":{"kind":"markdown","value":"```sari\nfresh : Int\n```"},"range":{"start":{"line":9,"character":8},"end":{"line":9,"character":19}}}}
  {"jsonrpc":"2.0","id":7,"result":{"uri":"file://ROOT/d%C3%A9%20j%C3%A0/Fresh.sari","range":{"start":{"line":0,"character":0},"end":{"line":0,"character":5}}}}
  {"jsonrpc":"2.0","id":8,"result":{"contents":{"kind":"markdown","value":"```sari\n-- Writes the text and a line feed; on a closed pipe it ends the process.\nprint : Text -> ()\n```"},"range":{"start":{"line":12,"character":13},"end":{"line":12,"character":26}}}}
  {"jsonrpc":"2.0","id":9,"result":null}
  {"jsonrpc":"2.0","id":20,"result":null}

Hover answers on every name of a file, not only on the names of expressions.
A type, written or declared, shows its declaration, and a class or a
capability its head and the signatures of its methods or operations. A
constructor or field where its type declares it, a parameter, a variable of a
pattern or a lambda, the name of a binding and a field of an update show their
type as the checker inferred it. A global, a method or an operation where it
is used shows its doc comment and declared signature, as `sari doc` prints
them, then the type at this use when it is narrower: `fold` on a list of Int
adds `-- here:` and its Int type. A method in an instance shows
the type of that instance. A module of `use`
shows its name, also under its alias. A word that only holds other
expressions, such as `when` or `with`, has no hover.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/hover.sari","languageId":"sari","version":1,"text":"use List, Clock, Text.Parse as Parse\n\ntype Config =\n  port : Int\n\ntype Problem\n  = Missing Text\n\ncapability Log\n  write : Text -> ()\n\nclass Describe a\n  describe : a -> Text\n\ninstance Describe Problem\n  describe (Missing name) = name\n\ncount : Clock => Config -> Result Int Problem -> Config\ncount config result =\n  started = Clock.now ()\n  when result is\n    Ok port -> config with port = List.fold (\\sum n -> sum + n) port [started.millis]\n    Err _ -> config\n\nparse : Text -> Maybe Int\nparse text = Parse.int text\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":0,"character":22}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":0,"character":31}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":2,"character":5}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":3,"character":2}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":6,"character":4}}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":8,"character":0}}}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":9,"character":2}}}
  > {"jsonrpc":"2.0","id":9,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":11,"character":6}}}
  > {"jsonrpc":"2.0","id":10,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":14,"character":0}}}
  > {"jsonrpc":"2.0","id":11,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":14,"character":9}}}
  > {"jsonrpc":"2.0","id":12,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":15,"character":2}}}
  > {"jsonrpc":"2.0","id":13,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":15,"character":20}}}
  > {"jsonrpc":"2.0","id":14,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":17,"character":8}}}
  > {"jsonrpc":"2.0","id":15,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":17,"character":27}}}
  > {"jsonrpc":"2.0","id":16,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":17,"character":34}}}
  > {"jsonrpc":"2.0","id":17,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":18,"character":6}}}
  > {"jsonrpc":"2.0","id":18,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":19,"character":2}}}
  > {"jsonrpc":"2.0","id":19,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":21,"character":7}}}
  > {"jsonrpc":"2.0","id":20,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":21,"character":27}}}
  > {"jsonrpc":"2.0","id":21,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":21,"character":39}}}
  > {"jsonrpc":"2.0","id":22,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":21,"character":46}}}
  > {"jsonrpc":"2.0","id":23,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":21,"character":30}}}
  > {"jsonrpc":"2.0","id":24,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/hover.sari"},"position":{"line":21,"character":22}}}
  > {"jsonrpc":"2.0","id":99,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/hover.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```sari\nmodule Text.Parse\n```"},"range":{"start":{"line":0,"character":17},"end":{"line":0,"character":27}}}}
  {"jsonrpc":"2.0","id":3,"result":{"contents":{"kind":"markdown","value":"```sari\nmodule Text.Parse\n```"},"range":{"start":{"line":0,"character":31},"end":{"line":0,"character":36}}}}
  {"jsonrpc":"2.0","id":4,"result":{"contents":{"kind":"markdown","value":"```sari\ntype Config =\n  port : Int\n```"}}}
  {"jsonrpc":"2.0","id":5,"result":{"contents":{"kind":"markdown","value":"```sari\nport : Int\n```"},"range":{"start":{"line":3,"character":2},"end":{"line":3,"character":6}}}}
  {"jsonrpc":"2.0","id":6,"result":{"contents":{"kind":"markdown","value":"```sari\nMissing : Text -> Problem\n```"},"range":{"start":{"line":6,"character":4},"end":{"line":6,"character":11}}}}
  {"jsonrpc":"2.0","id":7,"result":{"contents":{"kind":"markdown","value":"```sari\ncapability Log\n  write : Text -> ()\n```"}}}
  {"jsonrpc":"2.0","id":8,"result":{"contents":{"kind":"markdown","value":"```sari\nwrite : Text -> ()\n```"}}}
  {"jsonrpc":"2.0","id":9,"result":{"contents":{"kind":"markdown","value":"```sari\nclass Describe a\n  describe : a -> Text\n```"}}}
  {"jsonrpc":"2.0","id":10,"result":{"contents":{"kind":"markdown","value":"```sari\ninstance Describe Problem\n```"}}}
  {"jsonrpc":"2.0","id":11,"result":{"contents":{"kind":"markdown","value":"```sari\nclass Describe a\n  describe : a -> Text\n```"},"range":{"start":{"line":14,"character":9},"end":{"line":14,"character":17}}}}
  {"jsonrpc":"2.0","id":12,"result":{"contents":{"kind":"markdown","value":"```sari\ndescribe : Problem -> Text\n```"},"range":{"start":{"line":15,"character":2},"end":{"line":15,"character":10}}}}
  {"jsonrpc":"2.0","id":13,"result":{"contents":{"kind":"markdown","value":"```sari\nname : Text\n```"},"range":{"start":{"line":15,"character":20},"end":{"line":15,"character":24}}}}
  {"jsonrpc":"2.0","id":14,"result":{"contents":{"kind":"markdown","value":"```sari\n-- The wall-clock time.\ncapability Clock\n  -- The milliseconds since the Unix epoch.\n  now : () -> Duration\n```"},"range":{"start":{"line":17,"character":8},"end":{"line":17,"character":13}}}}
  {"jsonrpc":"2.0","id":15,"result":{"contents":{"kind":"markdown","value":"```sari\n-- The value of a step that worked, or the problem of one that failed.\n-- try gives the value of an Ok, or returns the Err from the function.\ntype Result a e\n  = Ok a\n  | Err e\n```"},"range":{"start":{"line":17,"character":27},"end":{"line":17,"character":33}}}}
  {"jsonrpc":"2.0","id":16,"result":{"contents":{"kind":"markdown","value":"```sari\n-- A 64-bit signed integer.\ntype Int\n```"},"range":{"start":{"line":17,"character":34},"end":{"line":17,"character":37}}}}
  {"jsonrpc":"2.0","id":17,"result":{"contents":{"kind":"markdown","value":"```sari\nconfig : Config\n```"},"range":{"start":{"line":18,"character":6},"end":{"line":18,"character":12}}}}
  {"jsonrpc":"2.0","id":18,"result":{"contents":{"kind":"markdown","value":"```sari\nstarted : Duration\n```"},"range":{"start":{"line":19,"character":2},"end":{"line":19,"character":9}}}}
  {"jsonrpc":"2.0","id":19,"result":{"contents":{"kind":"markdown","value":"```sari\nport : Int\n```"},"range":{"start":{"line":21,"character":7},"end":{"line":21,"character":11}}}}
  {"jsonrpc":"2.0","id":20,"result":{"contents":{"kind":"markdown","value":"```sari\nport : Int\n```"},"range":{"start":{"line":21,"character":27},"end":{"line":21,"character":31}}}}
  {"jsonrpc":"2.0","id":21,"result":{"contents":{"kind":"markdown","value":"```sari\n-- A left fold: fold f z [a, b] == f (f z a) b\nfold : (b -> a -> b) -> b -> List a -> b\n-- here: (Int -> Int -> Int) -> Int -> List Int -> Int\n```"},"range":{"start":{"line":21,"character":34},"end":{"line":21,"character":43}}}}
  {"jsonrpc":"2.0","id":22,"result":{"contents":{"kind":"markdown","value":"```sari\nsum : Int\n```"},"range":{"start":{"line":21,"character":46},"end":{"line":21,"character":49}}}}
  {"jsonrpc":"2.0","id":23,"result":{"contents":{"kind":"markdown","value":"```sari\nport : Int\n```"},"range":{"start":{"line":21,"character":27},"end":{"line":21,"character":31}}}}
  {"jsonrpc":"2.0","id":24,"result":null}
  {"jsonrpc":"2.0","id":99,"result":null}

A file with no `use` reaches standard modules by their names: hover shows
`Clock.Duration`, the capability `Net` of a context, `Dict`, `Net.get`,
`Dict.insert` and `Net.Response`, and a call of `Net.get` without `Net` in the
context is the usual error. A standard module has no file, so definition on
`Net.get` finds nothing.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/plain.sari","languageId":"sari","version":1,"text":"type Report =\n  waited : Clock.Duration\n\nrecord : Net, Console => Text -> Dict Text Int -> Dict Text Int\nrecord url seen =\n  when Net.get url is\n    Ok response -> Dict.insert url response.code seen\n    Err problem ->\n      Console.print (Net.describe problem)\n      seen\n\nfetch : Text -> Result Net.Response Net.Problem\nfetch url = Net.get url\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/plain.sari"},"position":{"line":1,"character":20}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/plain.sari"},"position":{"line":3,"character":9}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/plain.sari"},"position":{"line":3,"character":33}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/plain.sari"},"position":{"line":5,"character":12}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/plain.sari"},"position":{"line":6,"character":24}}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/plain.sari"},"position":{"line":11,"character":28}}}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/plain.sari"},"position":{"line":5,"character":12}}}
  > {"jsonrpc":"2.0","id":99,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/plain.sari","diagnostics":[{"range":{"start":{"line":12,"character":12},"end":{"line":12,"character":19}},"severity":1,"source":"sari","message":"Net.get needs capability Net, which is not in scope","relatedInformation":[{"location":{"uri":"file://ROOT/plain.sari","range":{"start":{"line":11,"character":0},"end":{"line":11,"character":47}}},"message":"fetch does not list Net in its context"}]}]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```sari\n-- A time or a span of time in milliseconds.\ntype Duration =\n  millis : Int\n```"},"range":{"start":{"line":1,"character":11},"end":{"line":1,"character":25}}}}
  {"jsonrpc":"2.0","id":3,"result":{"contents":{"kind":"markdown","value":"```sari\n-- HTTP requests.\ncapability Net\n  -- One HTTP GET of the URL; any status is Ok, and a redirect is not followed.\n  get : Text -> Result Response Problem\n```"},"range":{"start":{"line":3,"character":9},"end":{"line":3,"character":12}}}}
  {"jsonrpc":"2.0","id":4,"result":{"contents":{"kind":"markdown","value":"```sari\n-- An immutable dictionary ordered by key, as a red-black tree.\ntype Dict k v\n  = Leaf\n  | Node Color (Dict k v) k v (Dict k v)\n```"},"range":{"start":{"line":3,"character":33},"end":{"line":3,"character":37}}}}
  {"jsonrpc":"2.0","id":5,"result":{"contents":{"kind":"markdown","value":"```sari\n-- One HTTP GET of the URL; any status is Ok, and a redirect is not followed.\nget : Text -> Result Response Problem\n```"},"range":{"start":{"line":5,"character":7},"end":{"line":5,"character":14}}}}
  {"jsonrpc":"2.0","id":6,"result":{"contents":{"kind":"markdown","value":"```sari\n-- A dictionary that also holds the key with the value, in O(log n).\ninsert : Ord k => k -> v -> Dict k v -> Dict k v\n-- here: Text -> Int -> Dict Text Int -> Dict Text Int\n```"},"range":{"start":{"line":6,"character":19},"end":{"line":6,"character":30}}}}
  {"jsonrpc":"2.0","id":7,"result":{"contents":{"kind":"markdown","value":"```sari\n-- An HTTP response: its status code and body.\ntype Response =\n  code : Int\n  body : Text\n```"},"range":{"start":{"line":11,"character":23},"end":{"line":11,"character":35}}}}
  {"jsonrpc":"2.0","id":8,"result":null}
  {"jsonrpc":"2.0","id":99,"result":null}

A variable of a `[x | xs]` pattern shows its element or list type, and so
does a name inside a `[x | xs]` expression.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/cons.sari","languageId":"sari","version":1,"text":"pairs : List a -> List a\npairs items =\n  when items is\n    [first, second | rest] -> [second, first | pairs rest]\n    other -> other\n\nsum : List Int -> Int\nsum [x | xs] = x + sum xs\nsum [] = 0\n\ntotal : Int\ntotal = sum [1 | pairs [2, 3]]\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cons.sari"},"position":{"line":3,"character":5}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cons.sari"},"position":{"line":3,"character":21}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cons.sari"},"position":{"line":3,"character":31}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cons.sari"},"position":{"line":3,"character":53}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cons.sari"},"position":{"line":7,"character":5}}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cons.sari"},"position":{"line":7,"character":9}}}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cons.sari"},"position":{"line":7,"character":23}}}
  > {"jsonrpc":"2.0","id":9,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cons.sari"},"position":{"line":11,"character":17}}}
  > {"jsonrpc":"2.0","id":99,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/cons.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```sari\nfirst : a\n```"},"range":{"start":{"line":3,"character":5},"end":{"line":3,"character":10}}}}
  {"jsonrpc":"2.0","id":3,"result":{"contents":{"kind":"markdown","value":"```sari\nrest : List a\n```"},"range":{"start":{"line":3,"character":21},"end":{"line":3,"character":25}}}}
  {"jsonrpc":"2.0","id":4,"result":{"contents":{"kind":"markdown","value":"```sari\nsecond : a\n```"},"range":{"start":{"line":3,"character":31},"end":{"line":3,"character":37}}}}
  {"jsonrpc":"2.0","id":5,"result":{"contents":{"kind":"markdown","value":"```sari\nrest : List a\n```"},"range":{"start":{"line":3,"character":53},"end":{"line":3,"character":57}}}}
  {"jsonrpc":"2.0","id":6,"result":{"contents":{"kind":"markdown","value":"```sari\nx : Int\n```"},"range":{"start":{"line":7,"character":5},"end":{"line":7,"character":6}}}}
  {"jsonrpc":"2.0","id":7,"result":{"contents":{"kind":"markdown","value":"```sari\nxs : List Int\n```"},"range":{"start":{"line":7,"character":9},"end":{"line":7,"character":11}}}}
  {"jsonrpc":"2.0","id":8,"result":{"contents":{"kind":"markdown","value":"```sari\nxs : List Int\n```"},"range":{"start":{"line":7,"character":23},"end":{"line":7,"character":25}}}}
  {"jsonrpc":"2.0","id":9,"result":{"contents":{"kind":"markdown","value":"```sari\npairs : List a -> List a\n-- here: List Int -> List Int\n```"},"range":{"start":{"line":11,"character":17},"end":{"line":11,"character":22}}}}
  {"jsonrpc":"2.0","id":99,"result":null}

app requires Json by the path "../json". The open buffer of json/Json.sari
comes before the file on disk, and definition leads to it, not to a path
through "..". A manifest that does not parse becomes a diagnostic at the start
of the file; the packages are resolved again only when sari.pkg or sari.lock
change.

  $ cp app/sari.pkg manifest
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/app/main.sari","text":"use Json\n\nfirst : Text -> Text\nfirst text = Json.read text\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/json/Json.sari","text":"read : Text -> Int\nread _text = 1\n"}}}
  > AWAIT 4
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/app/main.sari"},"position":{"line":3,"character":18}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/app/main.sari"},"position":{"line":3,"character":18}}}
  > AWAIT 2
  > SHELL echo "require" >> app/sari.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/app/main.sari","version":2},"contentChanges":[{"text":"use Json\n\nfirst : Text -> Int\nfirst text = Json.read text\n"}]}}
  > AWAIT 2
  > SHELL cp manifest app/sari.pkg
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/app/main.sari","version":3},"contentChanges":[{"text":"use Json\n\nfirst : Text -> Int\nfirst text = Json.read text\n"}]}}
  > {"jsonrpc":"2.0","id":4,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/app/main.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/app/main.sari","diagnostics":[{"range":{"start":{"line":3,"character":13},"end":{"line":3,"character":27}},"severity":1,"source":"sari","message":"expected Text, found Int","relatedInformation":[{"location":{"uri":"file://ROOT/app/main.sari","range":{"start":{"line":2,"character":16},"end":{"line":2,"character":20}}},"message":"first declares this result type"}]}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/json/Json.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```sari\nread : Text -> Int\n```"},"range":{"start":{"line":3,"character":13},"end":{"line":3,"character":22}}}}
  {"jsonrpc":"2.0","id":3,"result":{"uri":"file://ROOT/json/Json.sari","range":{"start":{"line":0,"character":0},"end":{"line":0,"character":4}}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/app/main.sari","diagnostics":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"severity":1,"source":"sari","message":"ROOT/app/sari.pkg:3:1: expected package or require"}]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/json/Json.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/app/main.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/json/Json.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":4,"result":null}

A diagnostic carries its notes as relatedInformation: an argument that does
not fit `greet` points to the parameter type in Lib.sari, the same location
that `sari check` prints as a note.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/welcome.sari","text":"use Lib\n\nwelcome : Text\nwelcome = Lib.greet 1\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/welcome.sari","diagnostics":[{"range":{"start":{"line":3,"character":20},"end":{"line":3,"character":21}},"severity":1,"source":"sari","message":"expected Text, found Int","relatedInformation":[{"location":{"uri":"file://ROOT/Lib.sari","range":{"start":{"line":1,"character":8},"end":{"line":1,"character":12}}},"message":"greet declares this parameter type"}]}]}}
  {"jsonrpc":"2.0","id":2,"result":null}
  $ printf 'use Lib\n\nwelcome : Text\nwelcome = Lib.greet 1\n' > welcome.sari && sari check welcome.sari
  welcome.sari:4:21: expected Text, found Int
  Lib.sari:2:9: note: greet declares this parameter type
  [1]

An unused capability diagnostic spans just the capability in the context.

  $ session <<'JSON' | grep publishDiagnostics
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/format.sari","text":"format : Net => Text -> Text\nformat text = text\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/format.sari","diagnostics":[{"range":{"start":{"line":0,"character":9},"end":{"line":0,"character":12}},"severity":1,"source":"sari","message":"unused capability Net in the context of format"}]}}

A standard module has no file an editor can open, so a note into one is not a
related location: its text goes at the end of the message, where `sari check`
prints it as a note on `<std>/Console.sari`.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/loud.sari","text":"main : Console => List Text -> ()\nmain _ = Console.print 1\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/loud.sari","diagnostics":[{"range":{"start":{"line":1,"character":23},"end":{"line":1,"character":24}},"severity":1,"source":"sari","message":"expected Text, found Int (Console.print declares this parameter type in the standard module Console)"}]}}
  {"jsonrpc":"2.0","id":2,"result":null}
  $ printf 'main : Console => List Text -> ()\nmain _ = Console.print 1\n' > loud.sari && sari check loud.sari
  loud.sari:2:24: expected Text, found Int
  <std>/Console.sari:4:11: note: Console.print declares this parameter type
  [1]

A misplaced line in a block is published with the line where the block starts
as related information.

  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/case.sari","text":"f : Int -> Int\nf x =\n  when x is\n    0 -> 1\n   _ -> 2\n"}}}
  > AWAIT 1
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/case.sari","diagnostics":[{"range":{"start":{"line":4,"character":3},"end":{"line":4,"character":4}},"severity":1,"source":"sari","message":"expected this line at column 5, like the rest of its block, or at column 3 to close the block","relatedInformation":[{"location":{"uri":"file://ROOT/case.sari","range":{"start":{"line":3,"character":4},"end":{"line":3,"character":4}}},"message":"the block starts here"}]}]}}
  {"jsonrpc":"2.0","id":2,"result":null}

A nested file of a package sees what `sari check` sees: its sibling
Geometry.Area and the path dependency Money resolve from the root of shop, the
nearest directory above it with a sari.pkg. The diagnostic and its note are
those `sari check shop/Geometry/Shapes.sari` prints, and hover reaches into
both modules.

  $ mkdir -p shop/Geometry money
  $ printf 'package Shop\nrequire Money path "../money"\n' > shop/sari.pkg
  $ printf 'package Money\n' > money/sari.pkg
  $ printf 'cents : Int -> Int\ncents n = n * 100\n' > money/Money.sari
  $ printf 'side : Int\nside = 3\n' > shop/Geometry/Area.sari
  $ printf 'use Geometry.Area, Money\n\nprice : Int\nprice = Money.cents Geometry.Area.side\n\nlabel : Text\nlabel = Geometry.Area.side\n' > shop/Geometry/Shapes.sari
  $ sari check shop/Geometry/Shapes.sari
  shop/Geometry/Shapes.sari:7:9: expected Text, found Int
  shop/Geometry/Shapes.sari:6:9: note: label declares this result type
  [1]
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/shop/Geometry/Shapes.sari","text":"use Geometry.Area, Money\n\nprice : Int\nprice = Money.cents Geometry.Area.side\n\nlabel : Text\nlabel = Geometry.Area.side\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/shop/Geometry/Shapes.sari"},"position":{"line":3,"character":15}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/shop/Geometry/Shapes.sari"},"position":{"line":3,"character":35}}}
  > {"jsonrpc":"2.0","id":4,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/shop/Geometry/Shapes.sari","diagnostics":[{"range":{"start":{"line":6,"character":8},"end":{"line":6,"character":26}},"severity":1,"source":"sari","message":"expected Text, found Int","relatedInformation":[{"location":{"uri":"file://ROOT/shop/Geometry/Shapes.sari","range":{"start":{"line":5,"character":8},"end":{"line":5,"character":12}}},"message":"label declares this result type"}]}]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```sari\ncents : Int -> Int\n```"},"range":{"start":{"line":3,"character":8},"end":{"line":3,"character":19}}}}
  {"jsonrpc":"2.0","id":3,"result":{"contents":{"kind":"markdown","value":"```sari\nside : Int\n```"},"range":{"start":{"line":3,"character":20},"end":{"line":3,"character":38}}}}
  {"jsonrpc":"2.0","id":4,"result":null}

Definition reaches a written type name and the constructor of a pattern in
another module of the package; `Int` lives in a standard module, which has no
file, so it has no definition. References follow what the resolver bound a
name to: `Shapes.area` is found in the open main.sari and in Report.sari,
which is read from disk, but not as the parameter `area` of `scale`, and with
the declaration only when the request includes it. The outer `x` of `scale`
does not reach the `x` of the lambda that shadows it. Once Report.sari is open,
its unsaved buffer replaces the file on disk. The parameter `_x` of `constant`
is never used: its references are its declaration alone when the request
includes it and nothing otherwise, and its definition is itself.

  $ mkdir refs
  $ printf 'package Refs\n' > refs/sari.pkg
  $ printf 'type Shape\n  = Circle Int\n  | Square Int\n\narea : Shape -> Int\narea shape =\n  when shape is\n    Circle r -> r * r\n    Square s -> s * s\n' > refs/Shapes.sari
  $ printf 'use Shapes\n\nreport : Int\nreport = Shapes.area (Shapes.Circle 2)\n' > refs/Report.sari
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari","text":"use Shapes\n\ndouble : Shapes.Shape -> Int\ndouble shape = Shapes.area shape + Shapes.area shape\n\nbig : Shapes.Shape -> Bool\nbig shape =\n  when shape is\n    Shapes.Circle r -> r > 10\n    _ -> False\n\nscale : Int -> Int\nscale area =\n  x = area + 1\n  twice = \\x -> x * 2\n  twice x + x\n\nconstant : Int -> Int\nconstant _x = 1\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":2,"character":17}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":8,"character":12}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":2,"character":26}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/references","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":3,"character":23},"context":{"includeDeclaration":true}}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/references","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":3,"character":23},"context":{"includeDeclaration":false}}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/references","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":13,"character":2},"context":{"includeDeclaration":true}}}
  > {"jsonrpc":"2.0","id":8,"method":"textDocument/references","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":12,"character":6},"context":{"includeDeclaration":false}}}
  > {"jsonrpc":"2.0","id":9,"method":"textDocument/references","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":8,"character":12},"context":{"includeDeclaration":true}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/refs/Report.sari","text":"use Shapes\n\nreport : Int\nreport =\n  Shapes.area (Shapes.Square 1)\n"}}}
  > {"jsonrpc":"2.0","id":10,"method":"textDocument/references","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":3,"character":23},"context":{"includeDeclaration":false}}}
  > {"jsonrpc":"2.0","id":12,"method":"textDocument/references","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":18,"character":10},"context":{"includeDeclaration":true}}}
  > {"jsonrpc":"2.0","id":13,"method":"textDocument/references","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":18,"character":10},"context":{"includeDeclaration":false}}}
  > {"jsonrpc":"2.0","id":14,"method":"textDocument/definition","params":{"textDocument":{"uri":"file://ROOT/refs/main.sari"},"position":{"line":18,"character":10}}}
  > {"jsonrpc":"2.0","id":11,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/refs/main.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":2,"result":{"uri":"file://ROOT/refs/Shapes.sari","range":{"start":{"line":0,"character":5},"end":{"line":0,"character":10}}}}
  {"jsonrpc":"2.0","id":3,"result":{"uri":"file://ROOT/refs/Shapes.sari","range":{"start":{"line":1,"character":4},"end":{"line":1,"character":10}}}}
  {"jsonrpc":"2.0","id":4,"result":null}
  {"jsonrpc":"2.0","id":5,"result":[{"uri":"file://ROOT/refs/Report.sari","range":{"start":{"line":3,"character":16},"end":{"line":3,"character":20}}},{"uri":"file://ROOT/refs/Shapes.sari","range":{"start":{"line":4,"character":0},"end":{"line":4,"character":4}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":3,"character":22},"end":{"line":3,"character":26}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":3,"character":42},"end":{"line":3,"character":46}}}]}
  {"jsonrpc":"2.0","id":6,"result":[{"uri":"file://ROOT/refs/Report.sari","range":{"start":{"line":3,"character":16},"end":{"line":3,"character":20}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":3,"character":22},"end":{"line":3,"character":26}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":3,"character":42},"end":{"line":3,"character":46}}}]}
  {"jsonrpc":"2.0","id":7,"result":[{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":13,"character":2},"end":{"line":13,"character":3}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":15,"character":8},"end":{"line":15,"character":9}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":15,"character":12},"end":{"line":15,"character":13}}}]}
  {"jsonrpc":"2.0","id":8,"result":[{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":13,"character":6},"end":{"line":13,"character":10}}}]}
  {"jsonrpc":"2.0","id":9,"result":[{"uri":"file://ROOT/refs/Report.sari","range":{"start":{"line":3,"character":29},"end":{"line":3,"character":35}}},{"uri":"file://ROOT/refs/Shapes.sari","range":{"start":{"line":1,"character":4},"end":{"line":1,"character":10}}},{"uri":"file://ROOT/refs/Shapes.sari","range":{"start":{"line":7,"character":4},"end":{"line":7,"character":10}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":8,"character":11},"end":{"line":8,"character":17}}}]}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/refs/Report.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":10,"result":[{"uri":"file://ROOT/refs/Report.sari","range":{"start":{"line":4,"character":9},"end":{"line":4,"character":13}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":3,"character":22},"end":{"line":3,"character":26}}},{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":3,"character":42},"end":{"line":3,"character":46}}}]}
  {"jsonrpc":"2.0","id":12,"result":[{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":18,"character":9},"end":{"line":18,"character":11}}}]}
  {"jsonrpc":"2.0","id":13,"result":[]}
  {"jsonrpc":"2.0","id":14,"result":{"uri":"file://ROOT/refs/main.sari","range":{"start":{"line":18,"character":9},"end":{"line":18,"character":11}}}}
  {"jsonrpc":"2.0","id":11,"result":null}
Hover on a standard function shows its doc comment and signature, the same
text `sari doc` prints for it, and so does hover on a documented signature of
the open file. Where a use gives a polymorphic function a narrower type, as
`List.map show` on a list of Int, one more line shows the type at this use. The second check rebuilds the JSON string of the hover from the
lines `sari doc Text` prints for `slice`.

  $ session <<'JSON' | tee hover
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/cut.sari","text":"-- The first scalar of the text.\nfirst : Text -> Maybe Text\nfirst text = Text.slice 0 1 text\n\ncodes : List Int -> List Text\ncodes items = List.map show items\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cut.sari"},"position":{"line":2,"character":20}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cut.sari"},"position":{"line":1,"character":2}}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/hover","params":{"textDocument":{"uri":"file://ROOT/cut.sari"},"position":{"line":5,"character":20}}}
  > {"jsonrpc":"2.0","id":5,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"sari"}}}
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/cut.sari","diagnostics":[]}}
  {"jsonrpc":"2.0","id":2,"result":{"contents":{"kind":"markdown","value":"```sari\n-- The scalars between two zero-based offsets, the end excluded, or Nothing\n-- when out of range. slice 1 2 \"a😀b\" == Just \"😀\"\nslice : Int -> Int -> Text -> Maybe Text\n```"},"range":{"start":{"line":2,"character":13},"end":{"line":2,"character":23}}}}
  {"jsonrpc":"2.0","id":3,"result":{"contents":{"kind":"markdown","value":"```sari\n-- The first scalar of the text.\nfirst : Text -> Maybe Text\n```"}}}
  {"jsonrpc":"2.0","id":4,"result":{"contents":{"kind":"markdown","value":"```sari\n-- Applies the function to each element, first to last.\nmap : (a -> b) -> List a -> List b\n-- here: (Int -> Text) -> List Int -> List Text\n```"},"range":{"start":{"line":5,"character":14},"end":{"line":5,"character":22}}}}
  {"jsonrpc":"2.0","id":5,"result":null}
  $ sari doc Text | sed -n '/scalars between/,/^slice/p' | tee slice
  -- The scalars between two zero-based offsets, the end excluded, or Nothing
  -- when out of range. slice 1 2 "a😀b" == Just "😀"
  slice : Int -> Int -> Text -> Maybe Text
  $ grep -cFe "$(awk '{ gsub(/"/, "\\\""); printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }' slice)" hover
  1

With SARI_TIMINGS set, the server prints on standard error how long each
refresh took and how many of the open documents it rechecked, then at exit
the total time of each phase.

  $ export SARI_TIMINGS=1
  $ session <<'JSON' | grep '^stderr' | sed -E 's/ [0-9.]+ / N /'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"initialized","params":{}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/one.sari","text":"one : Int\none = 1\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/two.sari","text":"two : Int\ntwo = 2\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/one.sari","version":2},"contentChanges":[{"text":"one : Int\none = 3\n"}]}}
  > {"jsonrpc":"2.0","id":2,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  stderr: timing refresh N s rechecked 1 of 1 documents
  stderr: timing refresh N s rechecked 1 of 2 documents
  stderr: timing refresh N s rechecked 1 of 2 documents
  stderr: timing loading N s 3 calls
  stderr: timing typing N s 3 calls
  stderr: timing refresh N s 3 calls
  stderr: timing total N s
  stderr: timing peak-heap N MiB
  $ unset SARI_TIMINGS
