// Synchronous Linux guest sampling. Capture errno before returning to the caller.
#define _GNU_SOURCE
#include <dirent.h>
#include <stdio.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

// Start only in the disposable guest. The parent becomes the real PID 1.
int guest_start(void) {
  if (getpid() != 1) return -1;
  int pid = fork();
  return pid > 0 ? execl("/init", "/init", (char *)NULL) : pid;
}

long boot_us(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_BOOTTIME, &t)) _exit(2);
  return t.tv_sec * 1000000L + t.tv_nsec / 1000;
}

int guest_pids(char *out, int cap, int pid) {
  char path[96] = "/proc";
  if (pid > 0) snprintf(path, sizeof(path), "/proc/%d/task", pid);
  DIR *dir = opendir(path);
  if (!dir) return -1;
  int n = 0;
  for (;;) {
    errno = 0;
    struct dirent *entry = readdir(dir);
    if (!entry) {
      if (errno) n = -1;
      break;
    }
    size_t size = strlen(entry->d_name) + 1;
    if (size > (size_t)(cap - n)) { n = -1; break; }
    memcpy(out + n, entry->d_name, size);
    n += size;
  }
  closedir(dir);
  return n;
}

long guest_stat(const char *path, uint64_t *out) {
  struct stat st;
  if (stat(path, &st)) return -1;
  out[0] = st.st_dev;
  out[1] = st.st_ino;
  return st.st_size;
}

int guest_read(const char *path, unsigned char *buf, int cap) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -errno;
  int n = 0;
  while (n < cap) {
    ssize_t k = read(fd, buf + n, cap - n);
    if (k < 0 && errno == EINTR) continue;
    if (k <= 0) {
      if (k < 0) n = -errno;
      break;
    }
    n += k;
  }
  close(fd);
  return n == cap ? -EOVERFLOW : n;
}
