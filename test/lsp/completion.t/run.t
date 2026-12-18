`textDocument/completion` lists one group at a time, picked by the text before
the caret. Each item has an LSP kind and the signature as detail.

  $ session() {
  >   sed "s|ROOT|$PWD|g" > script
  >   ../lsp_frame.exe voxi lsp < script > output
  >   code=$?
  >   sed "s|$PWD|ROOT|g" output | grep -v publishDiagnostics
  >   return $code
  > }

Lib.voxi on disk has only `greet`; the editor adds `shout` without saving.
main.voxi always has the parse error `broken = = 1`, and each completion after a
dot leaves a dangling dot. Where no word touches the caret, completion checks a
copy of the buffer with a placeholder name at the caret, so `total + ` and `L.`
read as complete expressions.

After `total + `, the bindings in scope come first, innermost first: the
pattern's `total : Int` hides the outer `total : Text`, and the parameter
`limit : Int` hides the top-level `limit : Text`, so each is listed once. The
top-level names of the module follow, constructors included. After
`report.ti`, inside a word that already parses, come the fields of the record
type of `report`. After `L.` come the exports of Lib through its alias, read
from the unsaved buffer. After `Text.`, a standard module that main.voxi
reaches without a `use`, come its submodule Parse and its functions, and after
`Parse.` those of the alias of Text.Parse. After `report.`, the fields again.

  $ printf 'greet : Text -> Text\ngreet name = name\n' > Lib.voxi
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/Lib.voxi","languageId":"voxi","version":1,"text":"greet : Text -> Text\ngreet name = name\n\nshout : Text -> Text\nshout name = greet name ++ \"!\"\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/main.voxi","languageId":"voxi","version":1,"text":"use Lib as L\nuse Text.Parse as Parse\n\ntype Report =\n  status : Int\n  title : Text\n\nlimit : Text\nlimit = \"3\"\n\ncheck : Report -> Int -> Int\ncheck report limit =\n  total = report.title\n  when Parse.int total is\n    Just total -> total + \n    Nothing -> limit\n\nbroken = = 1\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":14,"character":26}}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":12,"character":18}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.voxi","version":2},"contentChanges":[{"text":"use Lib as L\nuse Text.Parse as Parse\n\ntype Report =\n  status : Int\n  title : Text\n\nlimit : Text\nlimit = \"3\"\n\ncheck : Report -> Int -> Int\ncheck report limit =\n  total = report.title\n  when Parse.int total is\n    Just total -> total + \n    Nothing -> L.\n\nbroken = = 1\n"}]}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":15,"character":17}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.voxi","version":2},"contentChanges":[{"text":"use Lib as L\nuse Text.Parse as Parse\n\ntype Report =\n  status : Int\n  title : Text\n\nlimit : Text\nlimit = \"3\"\n\ncheck : Report -> Int -> Int\ncheck report limit =\n  total = report.title\n  when Parse.int total is\n    Just total -> total + \n    Nothing -> Text.\n\nbroken = = 1\n"}]}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":15,"character":20}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.voxi","version":2},"contentChanges":[{"text":"use Lib as L\nuse Text.Parse as Parse\n\ntype Report =\n  status : Int\n  title : Text\n\nlimit : Text\nlimit = \"3\"\n\ncheck : Report -> Int -> Int\ncheck report limit =\n  total = report.title\n  when Parse.int total is\n    Just total -> total + \n    Nothing -> Parse.\n\nbroken = = 1\n"}]}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":15,"character":21}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.voxi","version":2},"contentChanges":[{"text":"use Lib as L\nuse Text.Parse as Parse\n\ntype Report =\n  status : Int\n  title : Text\n\nlimit : Text\nlimit = \"3\"\n\ncheck : Report -> Int -> Int\ncheck report limit =\n  total = report.title\n  when Parse.int total is\n    Just total -> total + \n    Nothing -> report.\n\nbroken = = 1\n"}]}}
  > {"jsonrpc":"2.0","id":7,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":15,"character":22}}}
  > {"jsonrpc":"2.0","id":99,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","id":2,"result":[{"label":"total","kind":6,"detail":"total : Int"},{"label":"report","kind":6,"detail":"report : Report"},{"label":"limit","kind":6,"detail":"limit : Int"},{"label":"check","kind":3,"detail":"check : Report -> Int -> Int"},{"label":"Report","kind":4,"detail":"Report : Int -> Text -> Report"}]}
  {"jsonrpc":"2.0","id":3,"result":[{"label":"status","kind":5,"detail":"status : Int"},{"label":"title","kind":5,"detail":"title : Text"}]}
  {"jsonrpc":"2.0","id":4,"result":[{"label":"greet","kind":3,"detail":"greet : Text -> Text"},{"label":"shout","kind":3,"detail":"shout : Text -> Text"}]}
  {"jsonrpc":"2.0","id":5,"result":[{"label":"Parse","kind":9},{"label":"byte_at","kind":3,"detail":"byte_at : Int -> Text -> Maybe Int"},{"label":"byte_length","kind":3,"detail":"byte_length : Text -> Int"},{"label":"byte_slice","kind":3,"detail":"byte_slice : Int -> Int -> Text -> Maybe Text"},{"label":"fold","kind":3,"detail":"fold : (a -> Int -> a) -> a -> Text -> a"},{"label":"from_scalar","kind":3,"detail":"from_scalar : Int -> Maybe Text"},{"label":"join","kind":3,"detail":"join : Text -> List Text -> Text"},{"label":"length","kind":3,"detail":"length : Text -> Int"},{"label":"lines","kind":3,"detail":"lines : Text -> List Text"},{"label":"slice","kind":3,"detail":"slice : Int -> Int -> Text -> Maybe Text"},{"label":"split_once","kind":3,"detail":"split_once : Text -> Text -> Maybe (Text, Text)"},{"label":"trim","kind":3,"detail":"trim : Text -> Text"}]}
  {"jsonrpc":"2.0","id":6,"result":[{"label":"float","kind":3,"detail":"float : Text -> Maybe Float"},{"label":"int","kind":3,"detail":"int : Text -> Maybe Int"}]}
  {"jsonrpc":"2.0","id":7,"result":[{"label":"status","kind":5,"detail":"status : Int"},{"label":"title","kind":5,"detail":"title : Text"}]}
  {"jsonrpc":"2.0","id":99,"result":null}

A path dependency of a package works the same: the unsaved `write` of Json
appears after its alias `J.` in the package App.

  $ mkdir app json
  $ printf 'package App\nrequire Json path "../json"\n' > app/voxi.pkg
  $ printf 'package Json\n' > json/voxi.pkg
  $ printf 'read : Text -> Text\nread text = text\n' > json/Json.voxi
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/json/Json.voxi","languageId":"voxi","version":1,"text":"read : Text -> Text\nread text = text\n\nwrite : Text -> Text\nwrite text = text\n"}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/app/main.voxi","languageId":"voxi","version":1,"text":"use Json as J\n\nfirst : Text -> Text\nfirst text = J.\n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/app/main.voxi"},"position":{"line":3,"character":15}}}
  > {"jsonrpc":"2.0","id":99,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","id":2,"result":[{"label":"read","kind":3,"detail":"read : Text -> Text"},{"label":"write","kind":3,"detail":"write : Text -> Text"}]}
  {"jsonrpc":"2.0","id":99,"result":null}

The placeholder is a name the buffer does not contain, so a parameter named
`voxi_completion` is still offered. With `use Lib as L`, `L.` lists the
exports of Lib and `Text.Parse.` lists the standard parsers. A local type
Text hides the standard modules under Text. The rejected alias in
`use Lib as Text` adds nothing to the standard completions after `Text.`.
Both `Text.length` and `Text.f` resolve, leaving just the alias diagnostic.

  $ printf 'f : Int -> Int\nf n = n + 1\n' > Lib.voxi
  $ session <<'JSON'
  > {"jsonrpc":"2.0","id":1,"method":"initialize","params":{"capabilities":{}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/main.voxi","languageId":"voxi","version":1,"text":"use Lib as L\n\ncount : Int -> Int\ncount voxi_completion = \n"}}}
  > {"jsonrpc":"2.0","id":2,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":3,"character":23}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.voxi","version":2},"contentChanges":[{"text":"use Lib as L\n\nfirst : Text -> Text\nfirst name = L.\n"}]}}
  > {"jsonrpc":"2.0","id":3,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":3,"character":15}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.voxi","version":3},"contentChanges":[{"text":"use Lib as L\n\nfirst : Text -> Maybe Int\nfirst name = Text.Parse.\n"}]}}
  > {"jsonrpc":"2.0","id":4,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":3,"character":24}}}
  > {"jsonrpc":"2.0","method":"textDocument/didOpen","params":{"textDocument":{"uri":"file://ROOT/Local.voxi","languageId":"voxi","version":1,"text":"type Text\n  = Plain Int\n\nfirst : Int -> Maybe Int\nfirst n = Text.\n"}}}
  > {"jsonrpc":"2.0","id":5,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/Local.voxi"},"position":{"line":4,"character":15}}}
  > {"jsonrpc":"2.0","method":"textDocument/didChange","params":{"textDocument":{"uri":"file://ROOT/main.voxi","version":4},"contentChanges":[{"text":"use Lib as Text\n\nn : Int\nn = Text.length \"\"\n\nm : Int\nm = Text.f 6\n"}]}}
  > {"jsonrpc":"2.0","id":6,"method":"textDocument/completion","params":{"textDocument":{"uri":"file://ROOT/main.voxi"},"position":{"line":3,"character":9}}}
  > {"jsonrpc":"2.0","id":99,"method":"shutdown","params":null}
  > {"jsonrpc":"2.0","method":"exit","params":null}
  > JSON
  {"jsonrpc":"2.0","id":1,"result":{"capabilities":{"positionEncoding":"utf-16","textDocumentSync":{"openClose":true,"change":1},"hoverProvider":true,"definitionProvider":true,"referencesProvider":true,"completionProvider":{"triggerCharacters":["."]},"documentFormattingProvider":true},"serverInfo":{"name":"voxi"}}}
  {"jsonrpc":"2.0","id":2,"result":[{"label":"voxi_completion","kind":6,"detail":"voxi_completion : Int"},{"label":"count","kind":3,"detail":"count : Int -> Int"}]}
  {"jsonrpc":"2.0","id":3,"result":[{"label":"f","kind":3,"detail":"f : Int -> Int"}]}
  {"jsonrpc":"2.0","id":4,"result":[{"label":"float","kind":3,"detail":"float : Text -> Maybe Float"},{"label":"int","kind":3,"detail":"int : Text -> Maybe Int"}]}
  {"jsonrpc":"2.0","id":5,"result":[]}
  {"jsonrpc":"2.0","id":6,"result":[{"label":"Parse","kind":9},{"label":"byte_at","kind":3,"detail":"byte_at : Int -> Text -> Maybe Int"},{"label":"byte_length","kind":3,"detail":"byte_length : Text -> Int"},{"label":"byte_slice","kind":3,"detail":"byte_slice : Int -> Int -> Text -> Maybe Text"},{"label":"fold","kind":3,"detail":"fold : (a -> Int -> a) -> a -> Text -> a"},{"label":"from_scalar","kind":3,"detail":"from_scalar : Int -> Maybe Text"},{"label":"join","kind":3,"detail":"join : Text -> List Text -> Text"},{"label":"length","kind":3,"detail":"length : Text -> Int"},{"label":"lines","kind":3,"detail":"lines : Text -> List Text"},{"label":"slice","kind":3,"detail":"slice : Int -> Int -> Text -> Maybe Text"},{"label":"split_once","kind":3,"detail":"split_once : Text -> Text -> Maybe (Text, Text)"},{"label":"trim","kind":3,"detail":"trim : Text -> Text"}]}
  {"jsonrpc":"2.0","id":99,"result":null}
  $ sed "s|$PWD|ROOT|g" output | grep "Text is a standard module"
  {"jsonrpc":"2.0","method":"textDocument/publishDiagnostics","params":{"uri":"file://ROOT/main.voxi","diagnostics":[{"range":{"start":{"line":0,"character":11},"end":{"line":0,"character":15}},"severity":1,"source":"voxi","message":"Text is a standard module"}]}}
