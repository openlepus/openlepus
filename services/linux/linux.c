#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <sys/mount.h>
#include <sys/syscall.h>
#include <sys/timex.h>
#include <time.h>
#include <string.h>
#include <unistd.h>

// All strings are borrowed, NUL-terminated bytes, valid for this call only.
// Supply a null options pointer and preserve errno across the FFI boundary.
int openlepus_mount(const char *source, const char *path, const char *type,
                    unsigned long flags) {
  return mount(source, path, type, flags, NULL) ? errno : 0;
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

// The clock writer is the only caller of the setter. Return errno so the
// MoonBit side can fail closed instead of continuing with a wrong epoch.
int openlepus_realtime_ns(long long *result) {
  struct timespec ts;
  if (clock_gettime(CLOCK_REALTIME, &ts)) return errno;
  *result = (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
  return 0;
}

int openlepus_set_realtime_ns(long long ns) {
  if (ns < 0) return EINVAL;
  struct timespec ts;
  ts.tv_sec = (time_t)(ns / 1000000000LL);
  ts.tv_nsec = (long)(ns % 1000000000LL);
  return clock_settime(CLOCK_REALTIME, &ts) ? errno : 0;
}

// ADJ_OFFSET_SINGLESHOT slews the clock like adjtime(3). It does not step
// and cannot move the clock by more than the kernel's slew limit per call.
int openlepus_slew_microseconds(long long us) {
  struct timex tx;
  memset(&tx, 0, sizeof tx);
  tx.modes = ADJ_OFFSET_SINGLESHOT;
  tx.offset = (long)us;
  if (adjtimex(&tx) < 0) return errno;
  return 0;
}
