#include <signal.h>
#include <stdio.h>
#include <unistd.h>

/* With arguments, runs them with SIGCHLD ignored, which exec keeps.
   Without, prints whether SIGCHLD is ignored. */
int main(int argc, char **argv) {
  if (argc > 1) {
    signal(SIGCHLD, SIG_IGN);
    execvp(argv[1], argv + 1);
    perror(argv[1]);
    return 127;
  }
  struct sigaction action;
  sigaction(SIGCHLD, NULL, &action);
  puts(action.sa_handler == SIG_IGN ? "ignored" : "default");
  return 0;
}
