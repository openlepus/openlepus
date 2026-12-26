// Isolated NTP guest fixture. No product code links this file.
#define _GNU_SOURCE
#include <errno.h>
#include <stdint.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <time.h>
#include <unistd.h>

int ntp_guest_start(void) {
  if (getpid() != 1) return EPERM;
  if (mount("proc", "/proc", "proc", MS_NOSUID, NULL)) return errno;
  if (mount("devtmpfs", "/dev", "devtmpfs", MS_NOSUID, NULL)) return errno;
  if (mount("tmpfs", "/run", "tmpfs", MS_NOSUID | MS_NODEV | MS_NOEXEC, "mode=0755")) return errno;
  return 0;
}

int ntp_clock_sample(int64_t *out) {
  struct timespec a, utc, b;
  // CLOCK_MONOTONIC is disciplined along with realtime. RAW is essential:
  // otherwise the reference would follow the very slew being measured.
  if (clock_gettime(CLOCK_MONOTONIC_RAW, &a) ||
      clock_gettime(CLOCK_REALTIME, &utc) ||
      clock_gettime(CLOCK_MONOTONIC_RAW, &b)) return errno;
  out[0] = a.tv_sec * 1000000000LL + a.tv_nsec;
  out[1] = utc.tv_sec * 1000000000LL + utc.tv_nsec;
  out[2] = b.tv_sec * 1000000000LL + b.tv_nsec;
  return 0;
}

int ntp_guest_poweroff(void) {
  if (getpid() != 1) return EPERM;
  return reboot(RB_POWER_OFF);
}
