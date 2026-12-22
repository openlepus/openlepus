#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <string.h>
#include <fcntl.h>
#include <linux/openat2.h>
#include <sys/syscall.h>
#include <sys/klog.h>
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

// At most 256 Linux names (255 bytes plus newline) and one lookahead.
// Byte zero is the truncation flag. The result includes this byte.
int openlepus_proc_list(const char *path, unsigned char *out, int cap) {
  struct open_how how = {
    .flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_DIRECTORY,
    .resolve = RESOLVE_NO_SYMLINKS
  };
  int fd = syscall(SYS_openat2, AT_FDCWD, path, &how, sizeof(how));
  if (fd < 0) return -errno;
  DIR *dir = fdopendir(fd);
  if (!dir) {
    int err = errno;
    close(fd);
    return -err;
  }
  if (cap < 1) { closedir(dir); return -EINVAL; }
  out[0] = 0;
  int used = 1, count = 0;
  for (;;) {
    errno = 0;
    struct dirent *entry = readdir(dir);
    if (!entry) {
      if (errno == EINTR) continue;
      if (errno) used = -errno;
      break;
    }
    const char *name = entry->d_name;
    if (!strcmp(name, ".") || !strcmp(name, "..")) continue;
    if (count++ == 256) {
      out[0] = 1;
      break;
    }
    size_t n = strlen(name);
    if (n >= (size_t)(cap - used) || strchr(name, '\n')) {
      used = -EOVERFLOW;
      break;
    }
    memcpy(out + used, name, n);
    used += n;
    out[used++] = '\n';
  }
  closedir(dir);
  return used;
}

// SYSLOG_ACTION_READ_ALL reads without consuming or clearing the ring.
// The caller owns a fixed bounded buffer. Errors are negative errno.
int openlepus_diagnostic_log(unsigned char *out, int capacity) {
  int count = klogctl(3, (char *)out, capacity);
  return count < 0 ? -errno : count;
}
