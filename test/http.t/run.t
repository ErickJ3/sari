`Net.get` makes one GET through libcurl in both backends. A server on
127.0.0.1 answers plain HTTP on one free port and HTTPS on another, with a
self-signed certificate made here.

  $ openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem \
  >   -days 1 -subj /CN=127.0.0.1 -addext subjectAltName=IP:127.0.0.1 2>/dev/null
  $ python3 server.py cert.pem key.pem 2>/dev/null &
  $ server=$!
  $ while [ ! -f ports ]; do sleep 0.1; done
  $ read http https < ports
  $ base=http://127.0.0.1:$http

Every status is a response, 4xx and 5xx included, and a redirect is not
followed. A body must be valid UTF-8 and at most 8 MiB, chunked or not, and
a gzip body stays compressed, so it is not UTF-8. A body cut short of its
Content-Length and a 200 KB header fail the transfer. The transfer bound
is 10 seconds; VOXI_HTTP_TIMEOUT_MS lowers it so that `/slow`, which
answers after 5, times out here. Anything but http:// and https:// is
refused before a connection, and port 1 has no listener. A NUL byte of a
body is printed as @.

  $ set -- $base/ok $base/empty $base/missing $base/moved $base/broken \
  >   $base/limit $base/large $base/chunked-limit $base/chunked-large \
  >   $base/binary $base/nul $base/gzip $base/short $base/header $base/slow \
  >   HTTP://127.0.0.1:$http/ok https://127.0.0.1:$https/ok \
  >   http://127.0.0.1:1/ ftp://127.0.0.1/ 127.0.0.1/ok "" http://
  $ export VOXI_HTTP_TIMEOUT_MS=500
  $ voxi run get.voxi "$@" | tee interpreted | tr '\0' @
  200 17 hello é € 😀
  200 0 
  404 8 not here
  301 5 moved
  500 6 broken
  200 8388608 (long)
  body too large
  200 8388608 (long)
  body too large
  body is not valid UTF-8
  200 3 a@b
  body is not valid UTF-8
  transfer failed
  transfer failed
  timeout
  200 17 hello é € 😀
  certificate not trusted
  connection refused
  unsupported scheme
  unsupported scheme
  unsupported scheme
  malformed URL

The built program prints the same, and only a program whose main receives
the real Net handler links libcurl.

  $ voxi build --debug get.voxi && ./get "$@" | diff interpreted - && echo same
  same

`examples/links.voxi` prints one tab-separated line per URL: the code and
the time a response took, or DEAD and the reason. Any response is alive, a
404 included, and the command exits 0; a timeout or an untrusted
certificate is dead, and it exits 1. The times and ports vary, so
they are shown as N and PORT.

  $ voxi build ../../examples/links.voxi
  $ for links in "voxi run ../../examples/links.voxi" ./links; do
  >   $links $base/ok $base/missing > alive; echo "exit $?"
  >   $links $base/slow https://127.0.0.1:$https/ok > dead; echo "exit $?"
  >   cat alive dead | sed -E "s/[0-9]+ ms$/N ms/; s/:($http|$https)\//:PORT\//"
  > done > both; sed -n 1,8p both
  exit 0
  exit 1
  http://127.0.0.1:PORT/ok	200	N ms
  http://127.0.0.1:PORT/missing	404	N ms
  2 alive, 0 dead
  http://127.0.0.1:PORT/slow	DEAD	timeout
  https://127.0.0.1:PORT/ok	DEAD	certificate not trusted
  0 alive, 2 dead
  $ sed -n 1,8p both > interpreted; sed -n 9,16p both | diff interpreted - && echo same
  same
`examples/stock` reads the stock of a store as JSON from the server, reads
its fields with `Json.Read` and prints a summary as one line of JSON. A
count sent as a text is reported on the standard error with its path, and
so are a body that is not JSON, a status other than 200 and a request that
fails, to a closed port or with a scheme other than HTTP; each exits 1.
The built program reports the same. The example requires the Json package
by a relative path, so both are copied with the same layout.

  $ mkdir -p tree/examples tree/packages
  $ cp -RL ../../examples/stock tree/examples && cp -RL ../../packages/json tree/packages
  $ voxi build --debug tree/examples/stock/main.voxi -o stock
  $ for stock in "voxi run tree/examples/stock/main.voxi" ./stock; do
  >   for url in $base/stock $base/stock-mistyped $base/ok $base/missing \
  >     http://127.0.0.1:1/stock ftp://127.0.0.1/stock; do
  >     $stock $url 2>&1; echo "exit $?"
  >   done
  > done > both; sed -n 1,12p both
  {"store":"Café Ópera","items":3,"units":42,"sold_out":["croissant"]}
  exit 0
  stock: expected Int at $.items[1].count, found String
  exit 1
  stock: invalid JSON at byte 0: expected a value
  exit 1
  stock: the server answered 404
  exit 1
  stock: connection refused
  exit 1
  stock: unsupported scheme
  exit 1
  $ sed -n 1,12p both > interpreted; sed -n 13,24p both | diff interpreted - && echo same
  same
  $ kill $server; wait $server 2>/dev/null
  [143]

A program that only uses a handler written in Voxi, such as `Net.offline`,
neither needs a network nor links libcurl, and `--emit-c` says when the C
file needs it.

  $ cat > offline.voxi <<'VOXI'
  > main : Console => List Text -> ()
  > main _ =
  >   with Net.offline
  >   when Net.get "https://example.org" is
  >     Ok response -> Console.print "{response.code}"
  >     Err problem -> Console.print (Net.describe problem)
  > VOXI
  $ voxi run offline.voxi
  network access is not available
  $ voxi build --emit-c offline.voxi && ./offline
  network access is not available
  $ grep -q curl offline.c || echo no curl
  no curl
  $ voxi build --emit-c get.voxi && head -1 get.c
  /* Uses libcurl for Net: link with -lcurl. */
