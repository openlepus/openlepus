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

#include <fcntl.h>
#include <linux/openat2.h>
#include <sys/syscall.h>
#include <sys/stat.h>
#include <unistd.h>

// Resolve all path components without following symlinks, including proc magic
// links. Borrow path/output, own the fd and capture errno before closing it.
int openlepus_diagnostic_read(const char *path, unsigned char *out, int cap) {
  struct open_how how = {
    .flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK,
    .resolve = RESOLVE_NO_SYMLINKS
  };
  int fd = syscall(SYS_openat2, AT_FDCWD, path, &how, sizeof(how));
  if (fd < 0) return -errno;
  struct stat s;
  int err = 0, used = 0;
  if (fstat(fd, &s)) err = errno;
  else if (!S_ISREG(s.st_mode)) err = EINVAL;
  while (!err && used < cap) {
    ssize_t count = read(fd, out + used, cap - used);
    if (count < 0) {
      if (errno == EINTR) continue;
      err = errno;
    } else if (!count) break;
    else used += count;
  }
  close(fd);
  return err ? -err : used;
}

#include <arpa/inet.h>
#include <stdlib.h>
#include <string.h>

// Procfs formats each 32-bit address word in native host byte order.
int openlepus_socket_address(const char *input, int ipv6, char *output) {
  size_t expected = ipv6 ? 32 : 8;
  if (strlen(input) != expected) return -1;
  unsigned char address[16];
  for (size_t i = 0; i < expected; i += 8) {
    char part[9];
    for (int j = 0; j < 8; j++) {
      char c = input[i + j];
      if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F'))) return -1;
      part[j] = c;
    }
    part[8] = 0;
    uint32_t word = (uint32_t)strtoul(part, NULL, 16);
    memcpy(address + i / 2, &word, sizeof(word));
  }
  if (!inet_ntop(ipv6 ? AF_INET6 : AF_INET, address, output, 64)) return -1;
  return (int)strlen(output);
}
