#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <time.h>
#include <unistd.h>

int openlepus_probe_fixture_open(void) {
  if (getpid() != 1) return -1;
  if (mount("devtmpfs", "/dev", "devtmpfs", 0, 0) && errno != EBUSY) return -1;
  for (int i = 0; i < 50; i++) {
    int fd = open("/dev/vda", O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd >= 0) return fd;
    struct timespec delay = {0, 100000000};
    nanosleep(&delay, 0);
  }
  return -1;
}

void openlepus_probe_fixture_poweroff(void) {
  reboot(RB_POWER_OFF);
  for (;;) pause();
}
