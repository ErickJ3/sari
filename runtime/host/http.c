#include <curl/curl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <time.h>

#define SR_HTTP_TIMEOUT_MS 10000L
#define SR_HTTP_MAX_BODY ((size_t)8 << 20)

static const sr_http__outcome sr_http_oom = {
    .tag = SR_HTTP__OUTCOME_REJECTED, .c_rejected = {NULL, 1}};

static sr_http__outcome sr_http_refused(const char *reason) {
  size_t len = strlen(reason);
  char *data = malloc(len);
  if (data) memcpy(data, reason, len);
  return (sr_http__outcome){.tag = SR_HTTP__OUTCOME_REJECTED,
                            .c_rejected = {data, len}};
}

typedef struct {
  char *bytes;
  size_t length, capacity;
  int too_large, no_memory;
} sr_http_body;

static size_t sr_http_write(char *data, size_t size, size_t count, void *to) {
  sr_http_body *body = to;
  size_t n = size * count;
  if (n > SR_HTTP_MAX_BODY - body->length) {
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

/* shortcut: SARI_HTTP_TIMEOUT_MS only lowers the bound, so that a test can
   time out quickly; make it an option of Net if programs need their own. */
static long sr_http_timeout(void) {
  const char *setting = getenv("SARI_HTTP_TIMEOUT_MS");
  long millis = setting ? strtol(setting, NULL, 10) : 0;
  return millis > 0 && millis < SR_HTTP_TIMEOUT_MS ? millis
                                                    : SR_HTTP_TIMEOUT_MS;
}

static const char *sr_http_reason(CURLcode code) {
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

static CURL *sr_http_easy(sr_in_text url, long timeout, sr_http_body *body,
                          sr_http__outcome *out) {
  if (memchr(url.data, 0, url.len)) {
    *out = sr_http_refused("malformed URL");
    return NULL;
  }
  if ((url.len < 7 || strncasecmp(url.data, "http://", 7)) &&
      (url.len < 8 || strncasecmp(url.data, "https://", 8))) {
    *out = sr_http_refused("unsupported scheme");
    return NULL;
  }
  char *terminated = url.len < SIZE_MAX ? malloc(url.len + 1) : NULL;
  if (!terminated) {
    *out = sr_http_oom;
    return NULL;
  }
  memcpy(terminated, url.data, url.len);
  terminated[url.len] = 0;
  CURL *curl = curl_easy_init();
  CURLcode code = curl ? curl_easy_setopt(curl, CURLOPT_URL, terminated)
                       : CURLE_OUT_OF_MEMORY;
  free(terminated);
  if (code != CURLE_OK) {
    if (curl) curl_easy_cleanup(curl);
    *out = code == CURLE_OUT_OF_MEMORY ? sr_http_oom
                                       : sr_http_refused("malformed URL");
    return NULL;
  }
  curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "http,https");
  curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 0L);
  curl_easy_setopt(curl, CURLOPT_TIMEOUT_MS, timeout);
  curl_easy_setopt(curl, CURLOPT_MAXFILESIZE_LARGE,
                   (curl_off_t)SR_HTTP_MAX_BODY);
  /* The native program runs main on its own thread, where a SIGALRM from
     the resolver would be fatal. */
  curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
  curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, sr_http_write);
  curl_easy_setopt(curl, CURLOPT_WRITEDATA, body);
  return curl;
}

static sr_http__outcome sr_http_finish(CURL *curl, CURLcode code,
                                      sr_http_body *body) {
  long status = 0;
  if (code == CURLE_OK) curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &status);
  curl_easy_cleanup(curl);
  if (code == CURLE_OK)
    return (sr_http__outcome){
        .tag = SR_HTTP__OUTCOME_RECEIVED,
        .c_received = {.f_code = status,
                       .f_body = {(unsigned char *)body->bytes, body->length}}};
  free(body->bytes);
  if (body->no_memory) return sr_http_oom;
  if (body->too_large) return sr_http_refused("body too large");
  if (code == CURLE_OPERATION_TIMEDOUT)
    return (sr_http__outcome){.tag = SR_HTTP__OUTCOME_EXPIRED};
  return sr_http_refused(sr_http_reason(code));
}

SR_HOST sr_http__outcome sr_host_get(sr_in_text url) {
  sr_http_body body = {0};
  sr_http__outcome out;
  CURL *curl = sr_http_easy(url, sr_http_timeout(), &body, &out);
  return curl ? sr_http_finish(curl, curl_easy_perform(curl), &body) : out;
}

static int64_t sr_http_now(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

/* A request of a batch: [curl] is set only while it is in the multi handle. */
typedef struct {
  CURL *curl;
  sr_http_body body;
} sr_http_transfer;

/* Gives [outcome] to every request that has no result yet: the transfers
   still in [multi], which it removes and cleans up first, and the requests
   from [started] on, which never started. */
static void sr_http_abandon(CURLM *multi, sr_http_transfer *transfers,
                            size_t started, size_t count, int outcome,
                            sr_http__outcome *out) {
  for (size_t i = 0; i < count; i++) {
    if (transfers[i].curl) {
      curl_multi_remove_handle(multi, transfers[i].curl);
      curl_easy_cleanup(transfers[i].curl);
      free(transfers[i].body.bytes);
      transfers[i].curl = NULL;
    } else if (i < started)
      continue;
    out[i] = outcome == SR_HTTP__OUTCOME_EXPIRED
                 ? (sr_http__outcome){.tag = SR_HTTP__OUTCOME_EXPIRED}
                 : sr_http_refused("transfer failed");
  }
}

SR_HOST sr_vector_http__outcome sr_host_get_all(int64_t limit, int64_t deadline,
                                               sr_in_texts requests) {
  size_t count = requests.len;
  if (!count) return (sr_vector_http__outcome){0};
  if (count > SIZE_MAX / sizeof(sr_http__outcome) ||
      count > SIZE_MAX / sizeof(sr_http_transfer))
    return (sr_vector_http__outcome){NULL, count};
  sr_http__outcome *out = malloc(count * sizeof *out);
  if (!out) return (sr_vector_http__outcome){NULL, count};
  if (limit < 1) {
    for (size_t i = 0; i < count; i++) out[i] = sr_http_refused("transfer failed");
    return (sr_vector_http__outcome){out, count};
  }
  long bound = sr_http_timeout();
  int64_t start = sr_http_now();
  sr_http_transfer *transfers = calloc(count, sizeof *transfers);
  CURLM *multi = curl_multi_init();
  if (!transfers || !multi) {
    free(out);
    free(transfers);
    if (multi) curl_multi_cleanup(multi);
    return (sr_vector_http__outcome){NULL, count};
  }
  size_t next = 0;
  int64_t active = 0;
  int abandoned = SR_HTTP__OUTCOME_RECEIVED;
  for (;;) {
    int64_t left = 1000;
    for (; active < limit && next < count; next++) {
      if (deadline >= 0 && sr_http_now() - start >= deadline) break;
      sr_http_transfer *t = &transfers[next];
      CURL *curl = sr_http_easy(requests.data[next], bound, &t->body,
                                &out[next]);
      if (!curl) continue;
      curl_easy_setopt(curl, CURLOPT_PRIVATE, (char *)t);
      if (curl_multi_add_handle(multi, curl) != CURLM_OK) {
        curl_easy_cleanup(curl);
        out[next] = sr_http_oom;
        continue;
      }
      t->curl = curl;
      active++;
    }
    if (deadline >= 0) left = deadline - (sr_http_now() - start);
    if (left <= 0) {
      abandoned = SR_HTTP__OUTCOME_EXPIRED;
      break;
    }
    if (active == 0) break;
    int running, queued;
    if (curl_multi_perform(multi, &running) != CURLM_OK) {
      abandoned = SR_HTTP__OUTCOME_REJECTED;
      break;
    }
    int ended = 0;
    CURLMsg *message;
    while ((message = curl_multi_info_read(multi, &queued))) {
      if (message->msg != CURLMSG_DONE) continue;
      CURL *curl = message->easy_handle;
      CURLcode code = message->data.result;
      char *private;
      curl_easy_getinfo(curl, CURLINFO_PRIVATE, &private);
      sr_http_transfer *t = (sr_http_transfer *)private;
      curl_multi_remove_handle(multi, curl);
      t->curl = NULL;
      out[t - transfers] = sr_http_finish(curl, code, &t->body);
      active--;
      ended = 1;
    }
    if (ended) continue;
    if (deadline >= 0) {
      left = deadline - (sr_http_now() - start);
      if (left <= 0) continue;
    }
    if (curl_multi_poll(multi, NULL, 0, left < 1000 ? (int)left : 1000,
                        NULL) != CURLM_OK) {
      abandoned = SR_HTTP__OUTCOME_REJECTED;
      break;
    }
  }
  if (abandoned != SR_HTTP__OUTCOME_RECEIVED)
    sr_http_abandon(multi, transfers, next, count, abandoned, out);
  curl_multi_cleanup(multi);
  free(transfers);
  return (sr_vector_http__outcome){out, count};
}
