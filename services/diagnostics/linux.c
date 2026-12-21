#include <errno.h>
#include <stdint.h>
#include <sys/klog.h>

// SYSLOG_ACTION_READ_ALL reads without consuming or clearing the ring.
// The caller owns a fixed bounded buffer. Errors are negative errno.
int openlepus_diagnostic_log(unsigned char *out, int capacity) {
  int count = klogctl(3, (char *)out, capacity);
  return count < 0 ? -errno : count;
}
