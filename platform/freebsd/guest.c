// Isolated FreeBSD guest only. Never touch a physical interface.
#ifndef __FreeBSD__
#error "FreeBSD arm64 guest required"
#endif
#include <sys/types.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/ioctl.h>
#include <sys/sockio.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <net/if.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <errno.h>
#include <ifaddrs.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#define STATE "/run/openlepus"
int lan_saved(unsigned char *bytes) {
  if (mkdir(STATE, 0700) && errno != EEXIST)
    return -1;
  // Keep the directory descriptor locked for the process lifetime.
  int dir = open(STATE, O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  struct stat st;
  if (dir < 0 || fstat(dir, &st) || st.st_uid != 0 || (st.st_mode & 077) ||
      flock(dir, LOCK_EX | LOCK_NB))
    return -1;
  FILE *f = fopen(STATE "/confirmed", "r");
  if (!f)
    return errno == ENOENT ? -2 : -1;
  int n = fread(bytes, 1, 2, f);
  if (ferror(f)) n = -1;
  fclose(f);
  return n;
}
int lan_commit(int n) {
  FILE *f = fopen(STATE "/next", "w");
  if (!f)
    return -1;
  int x = fputc(n, f);
  if (fclose(f) || x != n)
    return -1;
  return rename(STATE "/next", STATE "/confirmed");
}

void bsd_sample(uint64_t *out) {
  struct timespec t = {0};
  uint64_t bytes = 0;
  uint32_t free_pages = 0, inactive = 0;
  size_t size = sizeof bytes;
  clock_gettime(CLOCK_UPTIME, &t);
  sysctlbyname("hw.physmem", &bytes, &size, 0, 0);
  size = sizeof free_pages;
  sysctlbyname("vm.stats.vm.v_free_count", &free_pages, &size, 0, 0);
  size = sizeof inactive;
  sysctlbyname("vm.stats.vm.v_inactive_count", &inactive, &size, 0, 0);
  out[0] = t.tv_sec;
  out[1] = bytes;
  out[2] = free_pages;
  out[3] = inactive;
  out[4] = getpagesize();
}
int lan_snapshot(const char *name, uint32_t *pair) {
  struct ifaddrs *h;
  if (getifaddrs(&h))
    return -1;
  int n = 0;
  for (struct ifaddrs *p = h; p; p = p->ifa_next)
    if (p->ifa_addr && p->ifa_addr->sa_family == AF_INET &&
        !strcmp(p->ifa_name, name)) {
      if (n) { n = 2; break; }
      if (!p->ifa_netmask) {
        n = -1;
        break;
      }
      pair[0] = ntohl(((struct sockaddr_in *)p->ifa_addr)->sin_addr.s_addr);
      pair[1] = ntohl(((struct sockaddr_in *)p->ifa_netmask)->sin_addr.s_addr);
      n = 1;
    }
  freeifaddrs(h);
  return n;
}
int lan_activate(unsigned subnet) {
  if (subnet < 42 || subnet > 44)
    return -1;
  char cmd[96];
  snprintf(cmd, sizeof cmd, "/bin/sh /activate %u >>/run/changes 2>&1", subnet);
  return system(cmd);
}
