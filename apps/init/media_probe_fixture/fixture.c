#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sys/mount.h>
#include <time.h>
#include <unistd.h>

int openlepus_probe_fixture_mount(void) {
  if (getpid() != 1) return -1;
  if (mount("devtmpfs", "/dev", "devtmpfs", 0, 0) && errno != EBUSY) return -1;
  return 0;
}

int openlepus_probe_fixture_open(void) {
  return open("/dev/vda", O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
}
