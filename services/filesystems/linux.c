#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <moonbit.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <unistd.h>

// The two optional device volumes live directly under /. Pin the directory
// while sampling it. An uncovered mount point must never report root space.
static int volume_space(const char *path, struct statvfs *space) {
  int fd = open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
  if (fd < 0) return errno;
  struct stat root, volume;
  int error = 0;
  if (stat("/", &root) || fstat(fd, &volume)) error = errno;
  else if (volume.st_dev == root.st_dev) error = ENODEV;
  else if (fstatvfs(fd, space)) error = errno;
  close(fd);
  return error;
}

// Both buffers are borrowed for this call. Output holds three block counters and the fragment size.
int openlepus_diagnostic_space(const char *path, int volume, uint64_t *out) {
  if (Moonbit_array_length(out) < 4) return EINVAL;
  struct statvfs s;
  if (volume) {
    int error = volume_space(path, &s);
    if (error) return error;
  } else if (statvfs(path, &s)) return errno;
  out[0] = s.f_blocks;
  out[1] = s.f_bfree;
  out[2] = s.f_bavail;
  out[3] = s.f_frsize;
  return 0;
}
