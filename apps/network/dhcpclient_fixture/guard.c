#include <net/if.h>
#include <netinet/in.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

int openlepus_dhcp_fixture_guard(void) {
  if (getpid() != 1) return -1;
  return mount("proc", "/proc", "proc", 0, 0);
}

/* Only called after the disposable guest's kernel marker is verified. */
int openlepus_dhcp_fixture_jump(void) {
  struct timespec wall;
  if (getpid() != 1 || clock_gettime(CLOCK_REALTIME, &wall)) return -1;
  wall.tv_sec += 3600;
  return clock_settime(CLOCK_REALTIME, &wall);
}

int openlepus_dhcp_fixture_link_up(void) {
  if (getpid() != 1) return -1;
  int fd = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  if (fd < 0) return -1;
  struct ifreq iface = {.ifr_name = "eth0"};
  int result = ioctl(fd, SIOCGIFFLAGS, &iface);
  if (!result) {
    iface.ifr_flags |= IFF_UP;
    result = ioctl(fd, SIOCSIFFLAGS, &iface);
  }
  close(fd);
  return result;
}

/* Only the disposable PID 1 fixture may install its synthetic lease. */
int openlepus_dhcp_fixture_address(void) {
  if (getpid() != 1) return -1;
  int fd = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  if (fd < 0) return -1;
  struct ifreq iface = {.ifr_name = "eth0"};
  struct sockaddr_in address = {.sin_family = AF_INET,
                                .sin_addr.s_addr = htonl(0xc0000228)};
  memcpy(&iface.ifr_addr, &address, sizeof(address));
  int result = ioctl(fd, SIOCSIFADDR, &iface);
  if (!result) {
    address.sin_addr.s_addr = htonl(0xffffff00);
    memcpy(&iface.ifr_netmask, &address, sizeof(address));
    result = ioctl(fd, SIOCSIFNETMASK, &iface);
  }
  close(fd);
  return result;
}
