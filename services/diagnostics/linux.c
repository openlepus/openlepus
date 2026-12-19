#include <errno.h>
#include <stdint.h>
#include <sys/statvfs.h>
#include <sys/klog.h>

// Borrowed output contains three uint64 values. Capture errno immediately.
int openlepus_diagnostic_space(const char *path, uint64_t *out) {
  struct statvfs s;
  if (statvfs(path, &s)) return errno;
  uint64_t unit = s.f_frsize;
  if (unit && (s.f_blocks > UINT64_MAX / unit ||
               s.f_bavail > UINT64_MAX / unit ||
               s.f_bfree > UINT64_MAX / unit)) return EOVERFLOW;
  out[0] = s.f_blocks * unit;
  out[1] = s.f_bfree * unit;
  out[2] = s.f_bavail * unit;
  return 0;
}

// SYSLOG_ACTION_READ_ALL reads without consuming or clearing the ring.
// The caller owns a fixed bounded buffer. Errors are negative errno.
int openlepus_diagnostic_log(unsigned char *out, int capacity) {
  int count = klogctl(3, (char *)out, capacity);
  return count < 0 ? -errno : count;
}
