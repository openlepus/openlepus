// Read-only observations for the two disposable Linux guest probes.
#define _GNU_SOURCE
#include "proc.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

long boot_us(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_BOOTTIME, &t)) _exit(2);
  return t.tv_sec * 1000000L + t.tv_nsec / 1000;
}

// Reject a full buffer rather than interpret a truncated argument or PID.
int load(const char *path, char *buf, size_t size) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -1;
  size_t n = 0;
  ssize_t k = 0;
  while (n < size && (k = read(fd, buf + n, size - n))) {
    if (k < 0 && errno == EINTR) continue;
    if (k < 0) break;
    n += k;
  }
  close(fd);
  if (n == size) errno = EOVERFLOW;
  if (k < 0 || n == size) return -1;
  buf[n] = 0;
  return (int)n;
}

int proc(int pid, const char *key, char *buf, size_t size) {
  char path[64];
  int n = snprintf(path, sizeof path, "/proc/%d/%s", pid, key);
  return n > 0 && (size_t)n < sizeof path ? load(path, buf, size) : -1;
}

long field(const char *buf, const char *key) {
  const char *p = strstr(buf, key);
  if (!p) return -1;
  p += strlen(key);
  p += strspn(p, " \t");
  char *end;
  errno = 0;
  long value = strtol(p, &end, 10);
  if (errno || *p < '0' || *p > '9') return -1;
  if (!strncmp(end, " kB", 3)) end += 3;
  return !*end || *end == '\n' ? value : -1;
}

long pss(int pid) {
  char buf[4096];
  return proc(pid, "smaps_rollup", buf, sizeof buf) < 0 ? -1 : field(buf, "\nPss:");
}

// A missing file is valid for a shared provider. Never treat a bad PID as absent.
int pidfile(const char *path) {
  char buf[12], *end;
  int n = load(path, buf, sizeof buf);
  if (n < 0) return errno == ENOENT ? 0 : -1;
  if (buf[0] < '1' || buf[0] > '9') return -1;
  long pid = strtol(buf, &end, 10);
  return pid > 1 && pid <= INT_MAX && end + (*end == '\n') == buf + n ? (int)pid : -1;
}

int task_stat(int pid, struct task_stat *task) {
  char buf[1024];
  if (proc(pid, "stat", buf, sizeof buf) < 0) return 0;
  // Field 2 (comm) can contain spaces and parentheses.
  char *p = strrchr(buf, ')');
  if (!p || p[1] != ' ' || !p[2] || p[3] != ' ') return -1;
  if (strchr("ZXx", p[2])) return 0;
  p += 4;
  long f[23]; // Linux stat field numbers.
  for (int i = 4; i <= 22; i++) {
    char *end;
    errno = 0;
    f[i] = strtol(p, &end, 10);
    if (errno || end == p || *end != ' ') return -1;
    p = end + 1;
  }
  if (f[4] < 0 || f[4] > INT_MAX || f[22] < 0 ||
      f[14] < 0 || f[15] < 0 || f[14] > LONG_MAX - f[15]) return -1;
  *task = (struct task_stat){.parent = f[4], .ticks = f[14] + f[15], .start = f[22]};
  return 1;
}
