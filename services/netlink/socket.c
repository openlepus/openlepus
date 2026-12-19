#include <errno.h>
#include <linux/netlink.h>
#include <sys/socket.h>
#include <unistd.h>

int openlepus_route_open(void) {
  int fd = socket(AF_NETLINK, SOCK_RAW | SOCK_NONBLOCK | SOCK_CLOEXEC, NETLINK_ROUTE);
  return fd < 0 ? -errno : fd;
}

int openlepus_route_send(int fd, const unsigned char *data, int length) {
  struct sockaddr_nl kernel = {.nl_family = AF_NETLINK};
  ssize_t n = sendto(fd, data, length, 0, (struct sockaddr *)&kernel, sizeof(kernel));
  if (n < 0) return -errno;
  return n == length ? 0 : -EIO;
}

// sender is accepted only from the kernel. MSG_TRUNC invalidates the reply.
int openlepus_route_receive(int fd, unsigned char *data, int capacity, int *meta) {
  struct sockaddr_nl sender = {0};
  struct iovec iov = {.iov_base = data, .iov_len = (size_t)capacity};
  struct msghdr msg = {.msg_name = &sender, .msg_namelen = sizeof(sender), .msg_iov = &iov, .msg_iovlen = 1};
  ssize_t n = recvmsg(fd, &msg, MSG_DONTWAIT | MSG_TRUNC);
  if (n < 0) return -errno;
  meta[0] = msg.msg_namelen >= sizeof(sender) && sender.nl_family == AF_NETLINK && sender.nl_pid == 0;
  meta[1] = (msg.msg_flags & MSG_TRUNC) != 0 || n > capacity;
  return n > capacity ? capacity : (int)n;
}
