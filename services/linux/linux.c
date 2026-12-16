#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <sys/mount.h>
#include <sys/syscall.h>
#include <unistd.h>

// All strings are borrowed, NUL-terminated bytes, valid for this call only.
// Return errno before crossing the FFI boundary. Like the previous mount
// applet, allow one read-only retry when opening an ext4 device for writes fails.
int openlepus_mount(const char *source, const char *path, const char *type,
                     int ext4, int restricted) {
  unsigned long flags = ext4 ? 0 : MS_NOSUID;
  if (restricted) flags |= MS_NODEV | MS_NOSUID | MS_NOEXEC | MS_NOATIME;
  if (!mount(source, path, type, flags, NULL)) return 0;
  if (ext4 && (errno == EROFS || errno == EACCES)) {
    if (!mount(source, path, type, flags | MS_RDONLY, NULL)) return 0;
  }
  return errno;
}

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
