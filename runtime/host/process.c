/* Runs a program as a child process, the only process runner of Sari:
   both backends call it through the wrapper of ProcessIO.run, so they
   start, feed, drain, time out and reap a child the same way. It fills the
   private Finished or Failure of std/host/Process.sari, which the provider
   turns into the public values.

     parent                              child
     pipe x2 to x4 (CLOEXEC, all >= 3)
     fork ------------------------------> stdin <- pipe, outputs <- pipes or /dev/null
                                          close every other descriptor
                                          chdir, environ, execvp
     read report pipe <------------------ on failure: stage + errno, _exit
       EOF: exec succeeded
     poll: write input, drain stdout and stderr, until both close,
       the deadline passes or a stream passes the limit (then SIGKILL)
     wait4 */

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

typedef sr_in_process__command sr_command;
typedef sr_result_process__finished_process__failure sr_process_result;

typedef struct {
  unsigned char *data;
  size_t len, capacity;
} sr_capture;

enum { SR_PROCESS_RAN, SR_PROCESS_NOT_STARTED, SR_PROCESS_NO_DIRECTORY };

/* The reason of a failure to start for which memory ran out, which ends
   the run once the wrapper reads the result. */
static const char sr_process_no_memory[] = "out of memory";

/* A failure to start, of the program or of its directory: an errno, or 0
   with a static reason. */
static sr_process_result sr_process_failed(int stage, int error,
                                           const char *reason) {
  int directory = stage == SR_PROCESS_NO_DIRECTORY;
  sr_process_result r = {.tag = SR_FOREIGN_ERR};
  if (error == ENOENT) {
    r.err.tag = directory ? SR_PROCESS__FAILURE_MISSINGDIRECTORY
                          : SR_PROCESS__FAILURE_MISSING;
    return r;
  }
  if (error == EACCES || error == EPERM) {
    r.err.tag = directory ? SR_PROCESS__FAILURE_DENIEDDIRECTORY
                          : SR_PROCESS__FAILURE_DENIED;
    return r;
  }
  if (error) reason = strerror(error);
  sr_owned_text message = {NULL, 1};
  if (reason != sr_process_no_memory) {
    message.len = strlen(reason);
    message.data = malloc(message.len ? message.len : 1);
    if (message.data) memcpy(message.data, reason, message.len);
    else message.len = 1;
  }
  if (directory) {
    r.err.tag = SR_PROCESS__FAILURE_FAILEDDIRECTORY;
    r.err.c_failedDirectory = message;
  } else {
    r.err.tag = SR_PROCESS__FAILURE_FAILED;
    r.err.c_failed = message;
  }
  return r;
}

/* A NUL-terminated copy, or NULL with *reason set: to NULL when the text
   holds a zero byte, to sr_process_no_memory when the copy fails. */
static char *sr_process_string(sr_in_text s, const char **reason) {
  *reason = NULL;
  if (memchr(s.data, 0, s.len)) return NULL;
  char *c = s.len < SIZE_MAX ? malloc(s.len + 1) : NULL;
  if (!c) {
    *reason = sr_process_no_memory;
    return NULL;
  }
  memcpy(c, s.data, s.len);
  c[s.len] = 0;
  return c;
}

/* An array of count strings and the NULL that ends it, all NULL, or NULL
   when memory runs out. */
static char **sr_process_strings(size_t count) {
  char **strings =
      count < SIZE_MAX / sizeof *strings ? malloc((count + 1) * sizeof *strings)
                                         : NULL;
  if (strings)
    for (size_t i = 0; i <= count; i++) strings[i] = NULL;
  return strings;
}

static void sr_process_free_all(char **strings) {
  if (!strings) return;
  for (char **s = strings; *s; s++) free(*s);
  free(strings);
}

static int sr_process_named(const char *entry, sr_in_text name) {
  return strncmp(entry, name.data, name.len) == 0 && entry[name.len] == '=';
}

static int sr_process_same(sr_in_text a, sr_in_text b) {
  return a.len == b.len && memcmp(a.data, b.data, a.len) == 0;
}

/* The environment of the child, NULL-terminated, or NULL with *reason set.
   A variable of the command replaces an inherited one of the same name, and
   a later one replaces an earlier one. */
static char **sr_process_environment(const sr_command *c, const char **reason) {
  const sr_in_text *names = c->f_names.data, *values = c->f_values.data;
  size_t variables = c->f_names.len;
  if (c->f_values.len != variables)
    sr_abort("sari: internal error: environment names and values differ in "
             "length\n");
  for (size_t i = 0; i < variables; i++) {
    sr_in_text n = names[i], v = values[i];
    if (memchr(n.data, 0, n.len) || memchr(v.data, 0, v.len)) {
      *reason = "an environment variable holds a zero byte";
      return NULL;
    }
    if (n.len == 0 || memchr(n.data, '=', n.len)) {
      *reason = "an environment variable name is empty or holds =";
      return NULL;
    }
  }
  size_t inherited = 0;
  if (c->f_inherit)
    while (environ[inherited]) inherited++;
  char **env = sr_process_strings(inherited + variables);
  if (!env) goto no_memory;
  size_t count = 0;
  for (size_t i = 0; i < inherited; i++) {
    size_t j = 0;
    while (j < variables && !sr_process_named(environ[i], names[j])) j++;
    if (j < variables) continue;
    size_t length = strlen(environ[i]);
    if (!(env[count] = malloc(length + 1))) goto no_memory;
    memcpy(env[count++], environ[i], length + 1);
  }
  for (size_t i = 0; i < variables; i++) {
    size_t j = i + 1;
    while (j < variables && !sr_process_same(names[j], names[i])) j++;
    if (j < variables) continue;
    sr_in_text n = names[i], v = values[i];
    char *entry = malloc(n.len + v.len + 2);
    if (!entry) goto no_memory;
    memcpy(entry, n.data, n.len);
    entry[n.len] = '=';
    memcpy(entry + n.len + 1, v.data, v.len);
    entry[n.len + 1 + v.len] = 0;
    env[count++] = entry;
  }
  return env;
no_memory:
  sr_process_free_all(env);
  *reason = sr_process_no_memory;
  return NULL;
}

static void sr_process_close(int *fd) {
  if (*fd >= 0) close(*fd);
  *fd = -1;
}

/* Both ends close on exec and sit at 3 or above, so that the child's dup2
   onto 0, 1 and 2 never overwrites one it still needs. */
static int sr_process_pipe(int ends[2]) {
  if (pipe(ends) != 0) {
    ends[0] = ends[1] = -1;
    return errno;
  }
  for (int i = 0; i < 2; i++) {
    int moved = fcntl(ends[i], F_DUPFD_CLOEXEC, 3);
    int error = errno;
    close(ends[i]);
    ends[i] = moved;
    if (moved < 0) {
      sr_process_close(&ends[0]);
      sr_process_close(&ends[1]);
      return error;
    }
  }
  return 0;
}

static int64_t sr_process_now(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

/* Only async-signal-safe calls between fork and exec. */
static void sr_process_report(int fd, int stage, int error) {
  int message[2] = {stage, error};
  ssize_t ignored = write(fd, message, sizeof message);
  (void)ignored;
  _exit(127);
}

/* [ignored_child] is the SIGCHLD action this process had before run set
   it to the default, or NULL; the child gets it back. */
static void sr_process_child(int input, int out, int err, int report,
                             long open_max, const char *directory, char **argv,
                             char **env,
                             const struct sigaction *ignored_child) {
  sigset_t none;
  sigemptyset(&none);
  sigprocmask(SIG_SETMASK, &none, NULL);
  struct sigaction default_action;
  memset(&default_action, 0, sizeof default_action);
  default_action.sa_handler = SIG_DFL;
  sigaction(SIGPIPE, &default_action, NULL);
  if (ignored_child) sigaction(SIGCHLD, ignored_child, NULL);
  if (dup2(input, 0) < 0)
    sr_process_report(report, SR_PROCESS_NOT_STARTED, errno);
  if (out < 0) out = open("/dev/null", O_WRONLY);
  if (out < 0 || dup2(out, 1) < 0)
    sr_process_report(report, SR_PROCESS_NOT_STARTED, errno);
  if (err < 0) err = open("/dev/null", O_WRONLY);
  if (err < 0 || dup2(err, 2) < 0)
    sr_process_report(report, SR_PROCESS_NOT_STARTED, errno);
  for (long fd = 3; fd < open_max; fd++)
    if (fd != report) close((int)fd);
  if (directory && chdir(directory) != 0)
    sr_process_report(report, SR_PROCESS_NO_DIRECTORY, errno);
  environ = env;
  execvp(argv[0], argv);
  sr_process_report(report, SR_PROCESS_NOT_STARTED, errno);
}

/* Appends what one read gives; the stream ends at EOF, on an error or when
   memory runs out, which sets *no_memory. */
static int sr_process_drain(int fd, sr_capture *c, int64_t limit,
                            int *truncated, int *no_memory) {
  char chunk[65536];
  ssize_t got = read(fd, chunk, sizeof chunk);
  if (got < 0) return errno == EINTR || errno == EAGAIN;
  if (got == 0) return 0;
  size_t room = (size_t)limit - c->len;
  size_t kept = (size_t)got < room ? (size_t)got : room;
  if (c->len + kept > c->capacity) {
    size_t capacity = c->capacity ? c->capacity : 4096;
    while (capacity < c->len + kept) capacity *= 2;
    unsigned char *grown =
        c->data ? realloc(c->data, capacity) : malloc(capacity);
    if (!grown) {
      *no_memory = 1;
      return 0;
    }
    c->data = grown;
    c->capacity = capacity;
  }
  memcpy(c->data + c->len, chunk, kept);
  c->len += kept;
  if (kept < (size_t)got) *truncated = 1;
  return 1;
}

/* wait4 fails only for a child that is not this process's, so a failure
   is a defect. Both backends define sr_abort. */
static int sr_process_reap(pid_t pid, int *status, int options,
                           struct rusage *usage) {
  pid_t result;
  do {
    result = wait4(pid, status, options, usage);
  } while (result < 0 && errno == EINTR);
  if (result < 0) sr_abort("sari: cannot reap child\n");
  return result == pid;
}

static int64_t sr_process_cpu(struct timeval t) {
  return (int64_t)t.tv_sec * 1000 + t.tv_usec / 1000;
}

/* Feeds the input and drains both outputs until they close and the child
   has exited, all within the deadline, in milliseconds or negative for
   none. Once both outputs have closed, the child is checked every 10 ms,
   since only its exit can still end the input it may be reading. On the
   deadline, past the limit or out of memory the child is killed and
   reaped without draining the rest, since a process it started may hold
   its pipes open; it is killed before its pipes close, so that it cannot
   die of SIGPIPE first. */
static sr_process_result sr_process_wait(const sr_command *c, int64_t deadline,
                                         pid_t pid, int64_t start, int input,
                                         int out, int err) {
  int flags = fcntl(input, F_GETFL);
  if (flags >= 0) fcntl(input, F_SETFL, flags | O_NONBLOCK);
  struct pollfd fds[3] = {
      {c->f_input.len ? input : -1, POLLOUT, 0},
      {out, POLLIN, 0},
      {err, POLLIN, 0},
  };
  if (!c->f_input.len) close(input);
  sr_capture captures[3] = {{0}};
  size_t written = 0;
  struct rusage usage;
  int kill_now = 0, status = 0, reaped = 0;
  int truncated = 0, timed_out = 0, no_memory = 0;
  while (!kill_now) {
    int outputs_open = fds[1].fd >= 0 || fds[2].fd >= 0;
    if (!outputs_open && sr_process_reap(pid, &status, WNOHANG, &usage)) {
      reaped = 1;
      break;
    }
    if (!outputs_open && fds[0].fd < 0 && deadline < 0) break;
    int timeout = -1;
    if (deadline >= 0) {
      int64_t left = deadline - (sr_process_now() - start);
      if (left <= 0) {
        timed_out = kill_now = 1;
        break;
      }
      timeout = left > INT_MAX ? INT_MAX : (int)left;
    }
    if (!outputs_open && (timeout < 0 || timeout > 10)) timeout = 10;
    if (poll(fds, 3, timeout) < 0) {
      kill_now = errno != EINTR;
      continue;
    }
    if (fds[0].fd >= 0 && fds[0].revents) {
      ssize_t put = write(fds[0].fd, c->f_input.data + written,
                          c->f_input.len - written);
      if (put > 0) written += (size_t)put;
      if ((put < 0 && errno != EINTR && errno != EAGAIN) ||
          written == c->f_input.len)
        sr_process_close(&fds[0].fd);
    }
    for (int i = 1; i < 3; i++)
      if (fds[i].fd >= 0 && fds[i].revents &&
          !sr_process_drain(fds[i].fd, &captures[i], c->f_limit, &truncated,
                            &no_memory))
        sr_process_close(&fds[i].fd);
    kill_now = truncated || no_memory;
  }
  if (kill_now) kill(pid, SIGKILL);
  if (!reaped) sr_process_reap(pid, &status, 0, &usage);
  int64_t wall = sr_process_now() - start;
  for (int i = 0; i < 3; i++) sr_process_close(&fds[i].fd);
  if (no_memory) {
    free(captures[1].data);
    free(captures[2].data);
    return sr_process_failed(SR_PROCESS_NOT_STARTED, 0, sr_process_no_memory);
  }
  sr_process_result r = {.tag = SR_FOREIGN_OK};
  sr_process__finished *f = &r.ok;
  f->f_signaled = WIFSIGNALED(status);
  f->f_status = f->f_signaled ? WTERMSIG(status) : WEXITSTATUS(status);
  f->f_stdout = (sr_owned_bytes){captures[1].data, captures[1].len};
  f->f_stderr = (sr_owned_bytes){captures[2].data, captures[2].len};
  f->f_truncated = truncated;
  f->f_timed_out = timed_out;
  f->f_usage.f_wall_ms = wall;
  f->f_usage.f_user_ms = sr_process_cpu(usage.ru_utime);
  f->f_usage.f_system_ms = sr_process_cpu(usage.ru_stime);
  f->f_usage.f_peak_bytes = usage.ru_maxrss;
#ifdef __linux__
  f->f_usage.f_peak_bytes *= 1024;
#endif
  f->f_usage.f_minor_faults = usage.ru_minflt;
  f->f_usage.f_major_faults = usage.ru_majflt;
  f->f_usage.f_voluntary_switches = usage.ru_nvcsw;
  f->f_usage.f_involuntary_switches = usage.ru_nivcsw;
  return r;
}

SR_HOST sr_process_result sr_host_run_process(sr_command c) {
  if (c.f_limit < 0)
    return sr_process_failed(SR_PROCESS_NOT_STARTED, 0,
                             "the output limit is negative");
  int64_t deadline = -1;
  if (c.f_deadline.tag == SR_FOREIGN_JUST)
    deadline = c.f_deadline.value < 0 ? 0 : c.f_deadline.value;
  const char *reason = NULL;
  char *directory = NULL;
  if (c.f_directory.data &&
      !(directory = sr_process_string(c.f_directory, &reason)))
    return reason ? sr_process_failed(SR_PROCESS_NOT_STARTED, 0, reason)
                  : sr_process_failed(SR_PROCESS_NO_DIRECTORY, ENOENT, NULL);
  size_t count = c.f_arguments.len;
  char **argv = count < SIZE_MAX ? sr_process_strings(count + 1) : NULL;
  if (!argv) {
    free(directory);
    return sr_process_failed(SR_PROCESS_NOT_STARTED, 0, sr_process_no_memory);
  }
  int stage = SR_PROCESS_NOT_STARTED, error = 0;
  if (!(argv[0] = sr_process_string(c.f_program, &reason)))
    error = reason ? 0 : ENOENT;
  else
    for (size_t i = 0; i < count; i++)
      if (!(argv[i + 1] = sr_process_string(c.f_arguments.data[i], &reason))) {
        if (!reason) reason = "an argument holds a zero byte";
        break;
      }
  char **env = NULL;
  if (!error && !reason) env = sr_process_environment(&c, &reason);
  int pipes[4][2] = {{-1, -1}, {-1, -1}, {-1, -1}, {-1, -1}};
  for (int i = 0; env && i < 4 && !error; i++) {
    if ((i == 1 && c.f_discard_stdout) || (i == 2 && c.f_discard_stderr))
      continue;
    error = sr_process_pipe(pipes[i]);
  }
  sr_process_result r;
  int ran = 0;
  if (env && !error) {
    long open_max = sysconf(_SC_OPEN_MAX);
    /* shortcut: descriptors from 65536 up stay open in the child, use
       closefrom or close_range where every target has one. */
    if (open_max < 0 || open_max > 65536) open_max = 65536;
    /* With SIGCHLD ignored the system reaps the child itself and wait4
       cannot see how it ended, so the default holds until it is reaped. */
    struct sigaction saved, default_action;
    sigaction(SIGCHLD, NULL, &saved);
    int ignoring = saved.sa_handler == SIG_IGN;
    memset(&default_action, 0, sizeof default_action);
    default_action.sa_handler = SIG_DFL;
    if (ignoring) sigaction(SIGCHLD, &default_action, NULL);
    int64_t start = sr_process_now();
    pid_t pid = fork();
    if (pid == 0)
      sr_process_child(pipes[0][0], pipes[1][1], pipes[2][1], pipes[3][1],
                       open_max, directory, argv, env,
                       ignoring ? &saved : NULL);
    sr_process_close(&pipes[0][0]);
    sr_process_close(&pipes[1][1]);
    sr_process_close(&pipes[2][1]);
    sr_process_close(&pipes[3][1]);
    if (pid < 0) error = errno;
    else {
      int message[2];
      size_t got = 0;
      while (got < sizeof message) {
        ssize_t n = read(pipes[3][0], (char *)message + got,
                         sizeof message - got);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        got += (size_t)n;
      }
      if (got == sizeof message) {
        int status;
        sr_process_reap(pid, &status, 0, NULL);
        stage = message[0];
        error = message[1];
      } else {
        r = sr_process_wait(&c, deadline, pid, start, pipes[0][1],
                            pipes[1][0], pipes[2][0]);
        ran = 1;
        pipes[0][1] = pipes[1][0] = pipes[2][0] = -1;
      }
    }
    if (ignoring) sigaction(SIGCHLD, &saved, NULL);
  }
  for (int i = 0; i < 4; i++) {
    sr_process_close(&pipes[i][0]);
    sr_process_close(&pipes[i][1]);
  }
  free(directory);
  sr_process_free_all(argv);
  sr_process_free_all(env);
  return ran ? r : sr_process_failed(stage, error, reason);
}
