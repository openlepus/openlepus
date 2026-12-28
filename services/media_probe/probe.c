#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <linux/fs.h>
#include <stdint.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <unistd.h>

// Validate a borrowed, read-only descriptor. Device discovery and permission
// checks belong to the caller, not to a filename or a media classification.
int openlepus_media_probe_check(int fd, int64_t expected_size) {
  int flags = fcntl(fd, F_GETFL);
  struct stat st;
  if (expected_size <= 0 || flags < 0 || (flags & O_PATH) ||
      (flags & O_ACCMODE) != O_RDONLY || fstat(fd, &st)) return -1;
  uint64_t size;
  if (S_ISREG(st.st_mode)) {
    if (st.st_size < 0) return -1;
    size = (uint64_t)st.st_size;
  } else if (S_ISBLK(st.st_mode)) {
    if (ioctl(fd, BLKGETSIZE64, &size)) return -1;
  } else {
    return 0;
  }
  return size == (uint64_t)expected_size ? 1 : 0;
}

// Keep the borrowed buffer in place. After a short pread, resume at out + used
// without a second block buffer or a change to the owner's file offset.
int openlepus_media_probe_read(int fd, unsigned char *out, int size, int64_t offset) {
  int used = 0;
  while (used < size) {
    ssize_t n = pread(fd, out + used, (size_t)(size - used), offset + used);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) return -1;
    used += (int)n;
  }
  return 0;
}
