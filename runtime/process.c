/* Runs a program as a child process, the only process runner of Voxi:
   `voxi run` calls it through OCaml stubs, and `voxi build` pastes it into
   every program, so both backends start, feed, drain, time out and reap a
   child the same way. It knows nothing of Voxi values; the caller turns the
   result into a Finished or a Problem.

     parent                              child
     pipe x4 (CLOEXEC, all >= 3)
     fork ------------------------------> stdin, stdout, stderr <- pipes
                                          close every other descriptor
                                          chdir, environ, execvp
     read report pipe <------------------ on failure: stage + errno, _exit
       EOF: exec succeeded
     poll: write input, drain stdout and stderr, until both close,
       the deadline passes or a stream passes the limit (then SIGKILL)
     waitpid */

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

typedef struct {
  const char *bytes;
  size_t length;
} vx_span;

/* [directory] is NULL for the parent's working directory, [deadline] is in
   milliseconds, negative for none. */
typedef struct {
  vx_span program;
  const vx_span *arguments;
  size_t argument_count;
  const vx_span *directory;
  int inherit;
  const vx_span *names, *values;
  size_t variable_count;
  vx_span input;
  int64_t limit;
  int64_t deadline;
} vx_command;

typedef struct {
  char *bytes;
  size_t length, capacity;
} vx_capture;

enum { VX_PROCESS_RAN, VX_PROCESS_NOT_STARTED, VX_PROCESS_NO_DIRECTORY };

/* For a failure to start, [error] is an errno, or 0 with a static
   [reason]. The captures are malloc'd, for the caller to free, only for
   VX_PROCESS_RAN. */
typedef struct {
  int outcome, error;
  const char *reason;
  int signaled, status;
  vx_capture out, err;
  int truncated, timed_out;
} vx_finished;

enum { VX_PROBLEM_MISSING, VX_PROBLEM_DENIED, VX_PROBLEM_FAILED };

/* How both backends name an errno of a failure to start. */
static int vx_process_problem(const vx_finished *f, const char **message) {
  if (f->error == ENOENT) return VX_PROBLEM_MISSING;
  if (f->error == EACCES || f->error == EPERM) return VX_PROBLEM_DENIED;
  *message = f->error ? strerror(f->error) : f->reason;
  return VX_PROBLEM_FAILED;
}

static void *vx_process_alloc(size_t size) {
  void *p = malloc(size ? size : 1);
  if (!p) vx_abort("voxi: out of memory\n");
  return p;
}

/* A NUL-terminated copy, or NULL when the span holds a zero byte. */
static char *vx_process_string(vx_span s) {
  if (memchr(s.bytes, 0, s.length)) return NULL;
  char *c = vx_process_alloc(s.length + 1);
  memcpy(c, s.bytes, s.length);
  c[s.length] = 0;
  return c;
}

static void vx_process_free_all(char **strings) {
  if (!strings) return;
  for (char **s = strings; *s; s++) free(*s);
  free(strings);
}

static int vx_process_named(const char *entry, vx_span name) {
  return strncmp(entry, name.bytes, name.length) == 0 &&
         entry[name.length] == '=';
}

/* The environment of the child, NULL-terminated, or NULL with *reason set.
   A variable of the command replaces an inherited one of the same name, and
   a later one replaces an earlier one. */
static char **vx_process_environment(const vx_command *c, const char **reason) {
  for (size_t i = 0; i < c->variable_count; i++) {
    vx_span n = c->names[i], v = c->values[i];
    if (memchr(n.bytes, 0, n.length) || memchr(v.bytes, 0, v.length)) {
      *reason = "an environment variable holds a zero byte";
      return NULL;
    }
    if (n.length == 0 || memchr(n.bytes, '=', n.length)) {
      *reason = "an environment variable name is empty or holds =";
      return NULL;
    }
  }
  size_t inherited = 0;
  if (c->inherit)
    while (environ[inherited]) inherited++;
  char **env =
      vx_process_alloc((inherited + c->variable_count + 1) * sizeof *env);
  size_t count = 0;
  for (size_t i = 0; i < inherited; i++) {
    size_t j = 0;
    while (j < c->variable_count && !vx_process_named(environ[i], c->names[j]))
      j++;
    if (j == c->variable_count) {
      size_t length = strlen(environ[i]);
      env[count] = vx_process_alloc(length + 1);
      memcpy(env[count++], environ[i], length + 1);
    }
  }
  for (size_t i = 0; i < c->variable_count; i++) {
    size_t j = i + 1;
    while (j < c->variable_count &&
           !(c->names[j].length == c->names[i].length &&
             memcmp(c->names[j].bytes, c->names[i].bytes,
                    c->names[i].length) == 0))
      j++;
    if (j < c->variable_count) continue;
    vx_span n = c->names[i], v = c->values[i];
    char *entry = vx_process_alloc(n.length + v.length + 2);
    memcpy(entry, n.bytes, n.length);
    entry[n.length] = '=';
    memcpy(entry + n.length + 1, v.bytes, v.length);
    entry[n.length + 1 + v.length] = 0;
    env[count++] = entry;
  }
  env[count] = NULL;
  return env;
}

static void vx_process_close(int *fd) {
  if (*fd >= 0) close(*fd);
  *fd = -1;
}

/* Both ends close on exec and sit at 3 or above, so that the child's dup2
   onto 0, 1 and 2 never overwrites one it still needs. */
static int vx_process_pipe(int ends[2]) {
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
      vx_process_close(&ends[0]);
      vx_process_close(&ends[1]);
      return error;
    }
  }
  return 0;
}

static int64_t vx_process_now(void) {
  struct timespec now;
  clock_gettime(CLOCK_MONOTONIC, &now);
  return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

/* Only async-signal-safe calls between fork and exec. */
static void vx_process_report(int fd, int stage, int error) {
  int message[2] = {stage, error};
  ssize_t ignored = write(fd, message, sizeof message);
  (void)ignored;
  _exit(127);
}

/* [ignored_child] is the SIGCHLD action this process had before run set
   it to the default, or NULL; the child gets it back. */
static void vx_process_child(int input, int out, int err, int report,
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
  if (dup2(input, 0) < 0 || dup2(out, 1) < 0 || dup2(err, 2) < 0)
    vx_process_report(report, VX_PROCESS_NOT_STARTED, errno);
  for (long fd = 3; fd < open_max; fd++)
    if (fd != report) close((int)fd);
  if (directory && chdir(directory) != 0)
    vx_process_report(report, VX_PROCESS_NO_DIRECTORY, errno);
  environ = env;
  execvp(argv[0], argv);
  vx_process_report(report, VX_PROCESS_NOT_STARTED, errno);
}

/* Appends what one read gives; the stream ends at EOF or on an error. */
static int vx_process_drain(int fd, vx_capture *c, int64_t limit,
                            int *truncated) {
  char chunk[65536];
  ssize_t got = read(fd, chunk, sizeof chunk);
  if (got < 0) return errno == EINTR || errno == EAGAIN;
  if (got == 0) return 0;
  size_t room = (size_t)limit - c->length;
  size_t kept = (size_t)got < room ? (size_t)got : room;
  if (c->length + kept > c->capacity) {
    size_t capacity = c->capacity ? c->capacity : 4096;
    while (capacity < c->length + kept) capacity *= 2;
    c->bytes = realloc(c->bytes, capacity);
    if (!c->bytes) vx_abort("voxi: out of memory\n");
    c->capacity = capacity;
  }
  memcpy(c->bytes + c->length, chunk, kept);
  c->length += kept;
  if (kept < (size_t)got) *truncated = 1;
  return 1;
}

static void vx_process_reap(pid_t pid, int *status) {
  while (waitpid(pid, status, 0) < 0 && errno == EINTR) {
  }
}

/* Feeds the input and drains both outputs until they close and the child
   has exited, all within the deadline. Once both outputs have closed, the
   child is checked every 10 ms, since only its exit can still end the
   input it may be reading. On the deadline or past the limit the child is
   killed and reaped without draining the rest, since a process it started
   may hold its pipes open; it is killed before its pipes close, so that it
   cannot die of SIGPIPE first. */
static void vx_process_wait(const vx_command *c, pid_t pid, int64_t start,
                            int input, int out, int err, vx_finished *f) {
  int flags = fcntl(input, F_GETFL);
  if (flags >= 0) fcntl(input, F_SETFL, flags | O_NONBLOCK);
  struct pollfd fds[3] = {
      {c->input.length ? input : -1, POLLOUT, 0},
      {out, POLLIN, 0},
      {err, POLLIN, 0},
  };
  if (!c->input.length) close(input);
  f->out.bytes = vx_process_alloc(1);
  f->err.bytes = vx_process_alloc(1);
  vx_capture *captures[3] = {NULL, &f->out, &f->err};
  size_t written = 0;
  int kill_now = 0, status = 0, reaped = 0;
  while (!kill_now) {
    int outputs_open = fds[1].fd >= 0 || fds[2].fd >= 0;
    if (!outputs_open && waitpid(pid, &status, WNOHANG) != 0) {
      reaped = 1;
      break;
    }
    if (!outputs_open && fds[0].fd < 0 && c->deadline < 0) break;
    int timeout = -1;
    if (c->deadline >= 0) {
      int64_t left = c->deadline - (vx_process_now() - start);
      if (left <= 0) {
        f->timed_out = kill_now = 1;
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
      ssize_t put = write(fds[0].fd, c->input.bytes + written,
                          c->input.length - written);
      if (put > 0) written += (size_t)put;
      if ((put < 0 && errno != EINTR && errno != EAGAIN) ||
          written == c->input.length)
        vx_process_close(&fds[0].fd);
    }
    for (int i = 1; i < 3; i++)
      if (fds[i].fd >= 0 && fds[i].revents &&
          !vx_process_drain(fds[i].fd, captures[i], c->limit, &f->truncated))
        vx_process_close(&fds[i].fd);
    kill_now = f->truncated;
  }
  if (kill_now) kill(pid, SIGKILL);
  if (!reaped) vx_process_reap(pid, &status);
  for (int i = 0; i < 3; i++) vx_process_close(&fds[i].fd);
  f->signaled = WIFSIGNALED(status);
  f->status = f->signaled ? WTERMSIG(status) : WEXITSTATUS(status);
}

static void vx_process_run(const vx_command *c, vx_finished *f) {
  memset(f, 0, sizeof *f);
  f->outcome = VX_PROCESS_NOT_STARTED;
  if (c->limit < 0) {
    f->reason = "the output limit is negative";
    return;
  }
  char *directory = NULL;
  if (c->directory && !(directory = vx_process_string(*c->directory))) {
    f->outcome = VX_PROCESS_NO_DIRECTORY;
    f->error = ENOENT;
    return;
  }
  char **argv = vx_process_alloc((c->argument_count + 2) * sizeof *argv);
  size_t made = 0;
  argv[made] = vx_process_string(c->program);
  if (!argv[made]) f->error = ENOENT;
  else
    for (made = 1; made <= c->argument_count; made++)
      if (!(argv[made] = vx_process_string(c->arguments[made - 1]))) {
        f->reason = "an argument holds a zero byte";
        break;
      }
  argv[made] = NULL;
  char **env = NULL;
  if (made == c->argument_count + 1)
    env = vx_process_environment(c, &f->reason);
  int pipes[4][2] = {{-1, -1}, {-1, -1}, {-1, -1}, {-1, -1}};
  for (int i = 0; env && i < 4 && !f->error; i++)
    f->error = vx_process_pipe(pipes[i]);
  if (env && !f->error) {
    long open_max = sysconf(_SC_OPEN_MAX);
    /* shortcut: descriptors from 65536 up stay open in the child, use
       closefrom or close_range where every target has one. */
    if (open_max < 0 || open_max > 65536) open_max = 65536;
    /* With SIGCHLD ignored the system reaps the child itself and waitpid
       cannot see how it ended, so the default holds until it is reaped. */
    struct sigaction saved, default_action;
    sigaction(SIGCHLD, NULL, &saved);
    int ignoring = saved.sa_handler == SIG_IGN;
    memset(&default_action, 0, sizeof default_action);
    default_action.sa_handler = SIG_DFL;
    if (ignoring) sigaction(SIGCHLD, &default_action, NULL);
    int64_t start = vx_process_now();
    pid_t pid = fork();
    if (pid == 0)
      vx_process_child(pipes[0][0], pipes[1][1], pipes[2][1], pipes[3][1],
                       open_max, directory, argv, env,
                       ignoring ? &saved : NULL);
    vx_process_close(&pipes[0][0]);
    vx_process_close(&pipes[1][1]);
    vx_process_close(&pipes[2][1]);
    vx_process_close(&pipes[3][1]);
    if (pid < 0) f->error = errno;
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
        vx_process_reap(pid, &status);
        f->outcome = message[0];
        f->error = message[1];
      } else {
        f->outcome = VX_PROCESS_RAN;
        vx_process_wait(c, pid, start, pipes[0][1], pipes[1][0], pipes[2][0],
                        f);
        pipes[0][1] = pipes[1][0] = pipes[2][0] = -1;
      }
    }
    if (ignoring) sigaction(SIGCHLD, &saved, NULL);
  }
  for (int i = 0; i < 4; i++) {
    vx_process_close(&pipes[i][0]);
    vx_process_close(&pipes[i][1]);
  }
  free(directory);
  vx_process_free_all(argv);
  vx_process_free_all(env);
}
