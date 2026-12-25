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

uint64_t bsd_nonce(void) {
  uint64_t id;
  arc4random_buf(&id, sizeof id);
  return id;
}

#define STATE "/run/openlepus"
int lan_saved(void) {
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
    return errno == ENOENT ? 1 : -1;
  int n = fgetc(f);
  int valid = n >= 1 && n <= 3 && fgetc(f) == EOF && !ferror(f);
  fclose(f);
  return valid ? n : -1;
}
int lan_commit(int n) {
  if (n < 1 || n > 3)
    return -1;
  FILE *f = fopen(STATE "/next", "w");
  if (!f)
    return -1;
  int x = fputc(n, f);
  if (fclose(f) || x != n)
    return -1;
  return rename(STATE "/next", STATE "/confirmed");
}

int bsd_name(char *buf) {
  return gethostname(buf, 256) ? -1 : (int)strnlen(buf, 256);
}
uint64_t bsd_value(int i) {
  struct timespec t = {0};
  uint64_t bytes = 0;
  uint32_t pages = 0;
  size_t size = 8;
  if (i == 0) {
    clock_gettime(CLOCK_UPTIME, &t);
    return t.tv_sec;
  }
  if (i == 1) {
    sysctlbyname("hw.physmem", &bytes, &size, 0, 0);
    return bytes;
  }
  size = 4;
  if (i == 4) return getpagesize();
  sysctlbyname(i == 2 ? "vm.stats.vm.v_free_count" : "vm.stats.vm.v_inactive_count",
               &pages, &size, 0, 0);
  return pages;
}
uint32_t lan_addresses[3];
static int classify_lan(uint32_t address, uint32_t mask) {
  if (mask == 0xffffff00)
    for (int i = 0; i < 3; i++)
      if (address == lan_addresses[i]) return i + 1;
  return -1;
}
int lan_read(void) {
  struct ifaddrs *h;
  if (getifaddrs(&h))
    return -1;
  int n = 0;
  for (struct ifaddrs *p = h; p; p = p->ifa_next)
    if (p->ifa_addr && p->ifa_addr->sa_family == AF_INET &&
        !strcmp(p->ifa_name, "vtnet0")) {
      unsigned x = ntohl(((struct sockaddr_in *)p->ifa_addr)->sin_addr.s_addr);
      n = !n && p->ifa_netmask
              ? classify_lan(x, ntohl(((struct sockaddr_in *)p->ifa_netmask)->sin_addr.s_addr))
              : -1;
    }
  freeifaddrs(h);
  return n;
}
int lan_set(int n) {
  if (n < 1 || n > 3)
    return -1;
  char cmd[96];
  snprintf(cmd, sizeof cmd, "/bin/sh /activate %u >>/run/changes 2>&1", (lan_addresses[n - 1] >> 16) & 255);
  int r = system(cmd);
  fprintf(stderr, "switch %d rc=%d actual=%d\n", n, r, lan_read());
  return r || lan_read() != n;
}
