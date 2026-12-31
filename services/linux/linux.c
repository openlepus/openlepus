#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

// Both the host and the ARM64 guest have pidfd syscalls. The target musl
// headers do not require libc wrappers. A successful open transfers the
// descriptor to the caller. Never fall back to signalling a recycled PID.
int openlepus_pidfd(int pid) {
  int fd = syscall(SYS_pidfd_open, pid, 0);
  return fd < 0 ? -errno : fd;
}

int openlepus_send_signal(int fd, int sig) {
  if (!syscall(SYS_pidfd_send_signal, fd, sig, NULL, 0)) return 0;
  return errno;
}

// Borrow the path and the two-element MoonBit output for this call only.
int openlepus_run_ctime(const char *path, int64_t *out) {
  struct stat s;
  if (lstat(path, &s) || !S_ISREG(s.st_mode))
    return -1;
  out[0] = s.st_ctim.tv_sec;
  out[1] = s.st_ctim.tv_nsec;
  return 0;
}
