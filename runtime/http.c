/* One HTTP GET through libcurl, the only HTTP client of Voxi: `voxi run`
   calls it through OCaml stubs, and `voxi build` pastes it into programs
   whose main receives the real Net handler. It knows nothing of Voxi
   values; the caller turns the result into a Response or a Problem.

   Certificates and host names are verified as libcurl does by default,
   redirects are not followed, and every reason is one of a fixed set so
   that both backends print the same text whatever libcurl says. */

#include <curl/curl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#define VX_HTTP_TIMEOUT_MS 10000L
#define VX_HTTP_MAX_BODY ((size_t)8 << 20)

enum { VX_HTTP_RESPONSE, VX_HTTP_TIMEOUT, VX_HTTP_REFUSED, VX_HTTP_NO_MEMORY };

/* [body] is malloc'd, for the caller to free, only for VX_HTTP_RESPONSE;
   [reason] is a static string, only for VX_HTTP_REFUSED. */
typedef struct {
  int outcome;
  long code;
  char *body;
  size_t length;
  const char *reason;
} vx_http_result;

typedef struct {
  char *bytes;
  size_t length, capacity;
  int too_large, no_memory;
} vx_http_body;

static size_t vx_http_write(char *data, size_t size, size_t count, void *to) {
  vx_http_body *body = to;
  size_t n = size * count;
  if (n > VX_HTTP_MAX_BODY - body->length) {
    body->too_large = 1;
    return 0;
  }
  if (body->length + n > body->capacity) {
    size_t capacity = body->capacity ? body->capacity : 16384;
    while (capacity < body->length + n) capacity *= 2;
    char *bytes = realloc(body->bytes, capacity);
    if (!bytes) {
      body->no_memory = 1;
      return 0;
    }
    body->bytes = bytes;
    body->capacity = capacity;
  }
  memcpy(body->bytes + body->length, data, n);
  body->length += n;
  return n;
}

/* shortcut: VOXI_HTTP_TIMEOUT_MS only lowers the bound, so that a test can
   time out quickly; make it an option of Net if programs need their own. */
static long vx_http_timeout(void) {
  const char *setting = getenv("VOXI_HTTP_TIMEOUT_MS");
  long millis = setting ? strtol(setting, NULL, 10) : 0;
  return millis > 0 && millis < VX_HTTP_TIMEOUT_MS ? millis
                                                    : VX_HTTP_TIMEOUT_MS;
}

static const char *vx_http_reason(CURLcode code) {
  switch (code) {
  case CURLE_UNSUPPORTED_PROTOCOL:
    return "unsupported scheme";
  case CURLE_URL_MALFORMAT:
    return "malformed URL";
  case CURLE_COULDNT_RESOLVE_PROXY:
  case CURLE_COULDNT_RESOLVE_HOST:
    return "could not resolve host";
  case CURLE_COULDNT_CONNECT:
    return "connection refused";
  case CURLE_PEER_FAILED_VERIFICATION:
  case CURLE_SSL_ISSUER_ERROR:
    return "certificate not trusted";
  case CURLE_FILESIZE_EXCEEDED:
    return "body too large";
  default:
    return "transfer failed";
  }
}

static int vx_http_scheme(const char *url) {
  return strncasecmp(url, "http://", 7) == 0 ||
         strncasecmp(url, "https://", 8) == 0;
}

static void vx_http_get(const char *url, size_t length, long timeout,
                        vx_http_result *out) {
  memset(out, 0, sizeof *out);
  out->outcome = VX_HTTP_REFUSED;
  if (memchr(url, 0, length) != NULL) {
    out->reason = "malformed URL";
    return;
  }
  if (!vx_http_scheme(url)) {
    out->reason = "unsupported scheme";
    return;
  }
  CURL *curl = curl_easy_init();
  if (!curl) {
    out->outcome = VX_HTTP_NO_MEMORY;
    return;
  }
  vx_http_body body = {0};
  curl_easy_setopt(curl, CURLOPT_URL, url);
  curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "http,https");
  curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
  curl_easy_setopt(curl, CURLOPT_TIMEOUT_MS, timeout);
  curl_easy_setopt(curl, CURLOPT_MAXFILESIZE_LARGE,
                   (curl_off_t)VX_HTTP_MAX_BODY);
  /* The native program runs main on its own thread, where a SIGALRM from
     the resolver would be fatal. */
  curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, vx_http_write);
  curl_easy_setopt(curl, CURLOPT_WRITEDATA, &body);
  CURLcode code = curl_easy_perform(curl);
  if (code == CURLE_OK) {
    out->outcome = VX_HTTP_RESPONSE;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &out->code);
    out->body = body.bytes ? body.bytes : malloc(1);
    out->length = body.length;
    if (!out->body) out->outcome = VX_HTTP_NO_MEMORY;
  } else {
    free(body.bytes);
    if (body.no_memory)
      out->outcome = VX_HTTP_NO_MEMORY;
    else if (body.too_large)
      out->reason = "body too large";
    else if (code == CURLE_OPERATION_TIMEDOUT)
      out->outcome = VX_HTTP_TIMEOUT;
    else
      out->reason = vx_http_reason(code);
  }
  curl_easy_cleanup(curl);
}

typedef struct {
  const char *url;
  size_t length;
} vx_http_request;

static int64_t vx_http_now(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

/* Gets every request, at most [limit] at a time, into [out], in the order of
   [requests]. A negative [deadline] means none; once [deadline]
   milliseconds have passed, a transfer still running is cancelled and one
   not started never starts, and each gives VX_HTTP_TIMEOUT.

   shortcut: one transfer at a time, which keeps within any limit; overlap
   them with the curl multi interface when batches of slow hosts matter. */
static void vx_http_get_all(const vx_http_request *requests, size_t count,
                            int64_t limit, int64_t deadline,
                            vx_http_result *out) {
  (void)limit;
  long bound = vx_http_timeout();
  int64_t start = vx_http_now();
  for (size_t i = 0; i < count; i++) {
    long timeout = bound;
    if (deadline >= 0) {
      int64_t left = deadline - (vx_http_now() - start);
      if (left <= 0) {
        memset(&out[i], 0, sizeof out[i]);
        out[i].outcome = VX_HTTP_TIMEOUT;
        continue;
      }
      if (left < timeout) timeout = (long)left;
    }
    vx_http_get(requests[i].url, requests[i].length, timeout, &out[i]);
  }
}
