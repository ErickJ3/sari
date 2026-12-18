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
is 10 seconds; SARI_HTTP_TIMEOUT_MS lowers it so that `/slow`, which
answers after 5, times out here. Anything but http:// and https:// is
refused before a connection, and port 1 has no listener. A NUL byte of a
body is printed as @.

  $ set -- $base/ok $base/empty $base/missing $base/moved $base/broken \
  >   $base/limit $base/large $base/chunked-limit $base/chunked-large \
  >   $base/binary $base/nul $base/gzip $base/short $base/header $base/slow \
  >   HTTP://127.0.0.1:$http/ok https://127.0.0.1:$https/ok \
  >   http://127.0.0.1:1/ ftp://127.0.0.1/ 127.0.0.1/ok "" http://
  $ export SARI_HTTP_TIMEOUT_MS=500
  $ sari run get.sari "$@" | tee interpreted | tr '\0' @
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

  $ sari build --debug get.sari && ./get "$@" | diff interpreted - && echo same
  same

`examples/links.sari` prints one tab-separated line per URL: the code and
the time a response took, or DEAD and the reason. Any response is alive, a
404 included, and the command exits 0; a timeout or an untrusted
certificate is dead, and it exits 1. The times and ports vary, so
they are shown as N and PORT.

  $ sari build ../../examples/links.sari
  $ for links in "sari run ../../examples/links.sari" ./links; do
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
  $ sari build --debug tree/examples/stock/main.sari -o stock
  $ for stock in "sari run tree/examples/stock/main.sari" ./stock; do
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

`Fetch.get_all` gets a batch of requests with the same client and gives
one result per URL in the order of the URLs: a 404 and a refused
connection are results like any other. A limit below 1 gets nothing. The
deadline covers the whole batch: here `/slow`, which answers after 5
seconds, is cancelled after 1, with no bound on each transfer other than
the default 10 seconds, and the results that came before it are kept. The
built program prints the same.

  $ unset SARI_HTTP_TIMEOUT_MS
  $ sari build --debug batch.sari
  $ for batch in "sari run batch.sari" ./batch; do
  >   $batch 2 - $base/ok $base/missing http://127.0.0.1:1/ $base/empty $base/ok
  >   $batch 0 - $base/ok; echo "exit $?"
  >   start=$(date +%s)
  >   $batch 2 1000 $base/ok $base/missing $base/slow
  >   [ $(($(date +%s) - start)) -lt 4 ] && echo "within the deadline"
  > done > both; sed -n 1,11p both
  200 hello é € 😀
  404 not here
  connection refused
  200 
  200 hello é € 😀
  the limit must be at least 1, not 0
  exit 1
  200 hello é € 😀
  404 not here
  timeout
  within the deadline
  $ sed -n 1,11p both > interpreted; sed -n 12,22p both | diff interpreted - && echo same
  same

With a limit of 1, `/slow` holds the only slot until the deadline passes,
so `/hit` never starts: both are timeouts. A deadline of zero has passed
before the first request, so none of 50 starts, whatever the limit: the
server counts no request to `/hit` after either backend.

  $ hits=$(for i in $(seq 50); do echo $base/hit; done)
  $ for batch in "sari run batch.sari" ./batch; do
  >   $batch 1 1000 $base/slow $base/hit
  >   $batch 50 0 $hits | grep -cx timeout
  >   $batch 1 - $base/hits
  > done
  timeout
  timeout
  50
  200 0
  timeout
  timeout
  50
  200 0

With a limit of 2 the transfers overlap, but never three at once. The
server holds `/hold/1` until `/hold/2` has replied and `/hold/2` until
`/hold/1` has come, and 3 and 4 the same way, so each pair replies in
reverse order. A request left alone answers "alone" after 10 seconds,
the bound of a transfer, so a client that makes one request at a time
gets "alone" or a timeout here instead of hanging. `/state` waits until the server answers no request, at most 10
seconds, and gives that number, the most it answered at once and the
order of the replies, then clears the last two. A request that fails, to
a port with no listener, frees its slot for the next one like any other.

  $ sari run batch.sari 1 - $base/state > /dev/null
  $ for batch in "sari run batch.sari" ./batch; do
  >   $batch 2 - $base/hold/1 $base/hold/2 $base/hold/3 $base/hold/4
  >   $batch 1 - $base/state
  >   $batch 2 - http://127.0.0.1:1/ $base/hold/1 $base/hold/2 $base/missing
  >   $batch 1 - $base/state
  > done
  200 1
  200 2
  200 3
  200 4
  200 active 0, peak 2, replies 2 1 4 3
  connection refused
  200 1
  200 2
  404 not here
  200 active 0, peak 2, replies 2 1
  200 1
  200 2
  200 3
  200 4
  200 active 0, peak 2, replies 2 1 4 3
  connection refused
  200 1
  200 2
  404 not here
  200 active 0, peak 2, replies 2 1

The deadline leaves no transfer behind: right after `get_all` returns,
the same process finds the server answering nothing. The two `/slow` are
cancelled after a second and `/ok`, behind them, never starts.

  $ sari build --debug cancel.sari
  $ for cancel in "sari run cancel.sari" ./cancel; do
  >   $cancel $base/state $base/slow $base/slow $base/ok
  > done
  timeout
  timeout
  timeout
  200 active 0, peak 2, replies none
  timeout
  timeout
  timeout
  200 active 0, peak 2, replies none

`examples/links_batch.sari` checks the same links as one `Fetch.get_all`
batch, `LINKS_LIMIT` at a time (4 when unset), all within
`LINKS_TIMEOUT_MS` milliseconds when it is set. It prints a line per URL in
the order of the URLs, without the time each took, and the count, and
exits as `links.sari` does. With a limit of 2 the server answers two
requests at once and never three, and the reports keep the order of the
URLs although each pair replies in reverse. A program that made one
request at a time would leave `/hold/1` waiting past the 5 second
deadline: every link would be dead. On the deadline the two `/slow` are
cancelled, `/ok` behind them never starts, and the server is left
answering nothing. A malformed setting or a limit below 1 starts nothing
and exits 2.

  $ sari build --debug ../../examples/links_batch.sari
  $ for links in "sari run ../../examples/links_batch.sari" ./links_batch; do
  >   LINKS_LIMIT=2 LINKS_TIMEOUT_MS=5000 $links $base/hold/1 $base/hold/2 \
  >     $base/hold/3 $base/hold/4 $base/missing; echo "exit $?"
  >   ./batch 1 - $base/state
  >   LINKS_LIMIT=2 LINKS_TIMEOUT_MS=1000 $links $base/slow $base/slow $base/ok
  >   echo "exit $?"
  >   ./batch 1 - $base/state
  >   LINKS_LIMIT=0 $links $base/ok; echo "exit $?"
  >   LINKS_TIMEOUT_MS=soon $links $base/ok; echo "exit $?"
  > done 2>&1 | sed -E "s/:$http\//:PORT\//" > both; sed -n 1,18p both
  http://127.0.0.1:PORT/hold/1	200
  http://127.0.0.1:PORT/hold/2	200
  http://127.0.0.1:PORT/hold/3	200
  http://127.0.0.1:PORT/hold/4	200
  http://127.0.0.1:PORT/missing	404
  5 alive, 0 dead
  exit 0
  200 active 0, peak 2, replies 2 1 4 3
  http://127.0.0.1:PORT/slow	DEAD	timeout
  http://127.0.0.1:PORT/slow	DEAD	timeout
  http://127.0.0.1:PORT/ok	DEAD	timeout
  0 alive, 3 dead
  exit 1
  200 active 0, peak 2, replies none
  links_batch: the limit must be at least 1, not 0
  exit 2
  links_batch: LINKS_TIMEOUT_MS is not an integer
  exit 2
  $ sed -n 1,18p both > interpreted; sed -n 19,36p both | diff interpreted - && echo same
  same

A deadline of 1 ms can pass while 50 requests are being set up. The
clock is read before each request starts, so the requests not started by
then give a timeout and the others a timeout or their response.

  $ for batch in "sari run batch.sari" ./batch; do
  >   $batch 50 1 $hits |
  >     awk '!/^(timeout|200 slow)$/ { other++ } END { print NR, "results,", other + 0, "other" }'
  > done
  50 results, 0 other
  50 results, 0 other
  $ kill $server; wait $server 2>/dev/null
  [143]

With `Net.offline` and `Fetch.scripted` the generated C omits curl and
neither build passes it to the linker. The same compiler wrapper sees
`-lcurl` for a real handler.

  $ cat > trace-cc <<'SH'
  > for arg do
  >   case "$arg" in *curl*) echo "$arg" >> curl.args ;; esac
  > done
  > exec cc "$@"
  > SH
  $ touch curl.args
  $ cat > offline.sari <<'SARI'
  > main : Console => List Text -> ()
  > main _ =
  >   with Net.offline
  >   with Fetch.scripted (\request -> Net.get request.url)
  >   when Fetch.get_all 1 Nothing [Fetch.Request "https://example.org"] is
  >     Ok [Err problem] -> Console.print (Net.describe problem)
  >     _ -> Console.print "unexpected batch"
  > SARI
  $ sari run offline.sari
  network access is not available
  $ CC="sh $PWD/trace-cc" sari build --emit-c offline.sari && ./offline
  network access is not available
  $ CC="sh $PWD/trace-cc" sari build --emit-c --jobs 4 offline.sari -o split && ./split
  network access is not available
  $ grep curl offline.c split.units/*.c split.units/runtime.h
  [1]
  $ cat curl.args
  $ CC="sh $PWD/trace-cc" sari build --emit-c get.sari && head -1 get.c
  /* Uses libcurl for Net: link with -lcurl. */
  $ cat curl.args
  -lcurl
