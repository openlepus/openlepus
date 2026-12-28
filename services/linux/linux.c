#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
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
