#include <net/if.h>
#include <sys/ioctl.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <unistd.h>

int openlepus_dhcp_fixture_guard(void) {
  if (getpid() != 1) return -1;
  return mount("proc", "/proc", "proc", 0, 0);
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
