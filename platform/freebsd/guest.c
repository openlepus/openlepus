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

int bsd_equal(const unsigned char *a, const unsigned char *b) {
  return timingsafe_bcmp(a, b, 32) == 0;
}

void bsd_random(unsigned char *dst) { arc4random_buf(dst, 32); }
uint64_t bsd_nonce(void) {
  uint64_t id;
  arc4random_buf(&id, sizeof id);
  return id;
}

#define STATE "/tmp/openlepus"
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

// A conflicting alias or prefix is not ours to remove.
int lan_read(void) {
  struct ifaddrs *head;
  int n = 0;
  if (getifaddrs(&head))
    return -1;
  for (struct ifaddrs *p = head; p; p = p->ifa_next) {
    if (!p->ifa_addr || p->ifa_addr->sa_family != AF_INET ||
        strcmp(p->ifa_name, "lo0"))
      continue;
    uint32_t x = ntohl(((struct sockaddr_in *)p->ifa_addr)->sin_addr.s_addr);
    if ((x >> 8) != 0x0a2a00)
      continue;
    int host = x & 255;
    if (n || host < 1 || host > 3 || !p->ifa_netmask ||
        ntohl(((struct sockaddr_in *)p->ifa_netmask)->sin_addr.s_addr) !=
            0xffffff00) {
      n = -1;
      break;
    }
    n = host;
  }
  freeifaddrs(head);
  return n;
}
static int change(int add, int n) {
  struct ifaliasreq a = {0};
  strcpy(a.ifra_name, "lo0");
  struct sockaddr_in ip = {.sin_len = sizeof(ip),
                           .sin_family = AF_INET,
                           .sin_addr.s_addr = htonl(0x0a2a0000 + n)};
  memcpy(&a.ifra_addr, &ip, sizeof ip);
  ip.sin_addr.s_addr = htonl(0xffffff00);
  memcpy(&a.ifra_mask, &ip, sizeof ip);
  int s = socket(AF_INET, SOCK_DGRAM, 0);
  if (s < 0)
    return -1;
  int r = ioctl(s, add ? SIOCAIFADDR : SIOCDIFADDR, &a);
  if (r)
    perror("addr");
  close(s);
  return r;
}
int lan_set(int n) {
  int old = lan_read();
  if (old < 0 || n < 1 || n > 3)
    return -1;
  if (old == n)
    return 0;
  if (old && change(0, old))
    return -1;
  if (change(1, n)) {
    if (old)
      change(1, old);
    return -1;
  }
  return lan_read() != n;
}
int bsd_name(char *buf) {
  return gethostname(buf, 256) ? -1 : (int)strnlen(buf, 256);
}
uint64_t bsd_value(int i) {
  struct timespec t = {0};
  uint64_t bytes = 0;
  uint32_t freepages = 0, inactive = 0;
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
  sysctlbyname("vm.stats.vm.v_free_count", &freepages, &size, 0, 0);
  sysctlbyname("vm.stats.vm.v_inactive_count", &inactive, &size, 0, 0);
  return (uint64_t)(freepages + inactive) * getpagesize();
}
