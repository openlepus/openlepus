#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

// Shared by the actual network restart owner and the firmware writer. Never
// unlink the file: doing so could split one lock into two different inodes.
int lepus_change_gate_acquire(void) {
  if (geteuid() != 0) return -EACCES;
  int dir = open("/run", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (dir < 0) return -errno;
  struct stat st;
  int fd = -1, result = -EACCES;
  if (fstat(dir, &st) || !S_ISDIR(st.st_mode) || st.st_uid || (st.st_mode & 0022)) goto done;
  fd = openat(dir, "lepus-change.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0600);
  if (fd < 0) { result = -errno; goto done; }
  if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_uid || st.st_nlink != 1 || (st.st_mode & 0077)) goto done;
  if (flock(fd, LOCK_EX | LOCK_NB)) { result = -errno; goto done; }
  result = fd;
  fd = -1;
done:
  if (fd >= 0) close(fd);
  close(dir);
  return result;
}
