// Guest-only progress source and serial faults. Never link into device-init.
#define _GNU_SOURCE
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static pid_t observer;
static int reader;

int watchdog_lab_start(void) {
  int p[2];
  // Fork before opening /dev/watchdog0. Only PID 1 can feed the device.
  if (getpid() != 1 || pipe2(p, O_CLOEXEC | O_NONBLOCK)) return -1;
  observer = fork();
  if (observer < 0) return -1;
  if (!observer) {
    close(p[0]);
    for (;;) {
      struct timespec ts;
      if (clock_gettime(CLOCK_MONOTONIC, &ts)) _exit(1);
      int64_t stamp = ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
      if (write(p[1], &stamp, sizeof stamp) != sizeof stamp) _exit(1);
      usleep(500000);
    }
  }
  close(p[1]);
  reader = p[0];
  return 0;
}

int64_t watchdog_lab_checkpoint(void) {
  static int64_t last = -1;
  struct pollfd tty = {.fd = STDIN_FILENO, .events = POLLIN};
  if (poll(&tty, 1, 0) > 0 && (tty.revents & POLLIN)) {
    char cmd[32] = {0};
    if (read(0, cmd, sizeof cmd - 1) > 0) {
      if (!strcmp(cmd, "supervisor\n")) {
        int status;
        if (!kill(observer, SIGSTOP) &&
            waitpid(observer, &status, WUNTRACED) == observer && WIFSTOPPED(status))
          puts("watchdog lab: supervisor stalled");
      } else if (!strcmp(cmd, "init\n")) {
        puts("watchdog lab: PID 1 blocked");
        for (;;) pause();
      }
    }
  }
  int64_t stamp;
  while (read(reader, &stamp, sizeof stamp) == sizeof stamp) last = stamp;
  return last;
}
