// Synchronous I/O for the disposable observer. No controller writes.
#include <arpa/inet.h>
#include <poll.h>
#include <sys/inotify.h>
#include <unistd.h>

extern long boot_us(void);

long x3_hz(void) { return sysconf(_SC_CLK_TCK); }

int x3_watch(void) {
  int fd = inotify_init1(IN_CLOEXEC);
  if (fd < 0 || inotify_add_watch(fd, "/run", IN_OPEN | IN_MOVED_TO) >= 0) return fd;
  close(fd);
  return -1;
}

// Borrow both buffers for a single connected datagram. MSG_TRUNC reports
// the full length even if an oversized response fills the receive buffer.
long x3_exchange(const unsigned char *q, int size, unsigned char *r, int cap) {
  struct sockaddr_in peer = {.sin_family = AF_INET, .sin_port = htons(53),
                             .sin_addr.s_addr = inet_addr("10.42.0.1")};
  int fd = socket(AF_INET, SOCK_DGRAM, 0);
  if (fd < 0) return -1;
  long stamp = -1;
  struct pollfd p = {.fd = fd, .events = POLLIN};
  if (!connect(fd, (struct sockaddr *)&peer, sizeof peer)) {
    stamp = -2;
    if (send(fd, q, size, 0) == size && poll(&p, 1, 500) == 1) {
      ssize_t n = recv(fd, r, cap, MSG_DONTWAIT | MSG_TRUNC);
      stamp = boot_us();
      if (n != cap) stamp = -3;
    }
  }
  close(fd);
  return stamp;
}
