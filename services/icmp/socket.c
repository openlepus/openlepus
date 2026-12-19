#include <arpa/inet.h>
#include <errno.h>
#include <netinet/ip_icmp.h>
#include <sys/socket.h>
#include <unistd.h>

// Datagram ICMP sockets avoid raw-socket privilege when ping_group_range allows it.
// A connected socket also limits replies and asynchronous errors to this peer.
int openlepus_echo_open(const char *target, int *identifier) {
  struct sockaddr_in peer = {.sin_family = AF_INET};
  if (inet_pton(AF_INET, target, &peer.sin_addr) != 1) return -EINVAL;
  int fd = socket(AF_INET, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, IPPROTO_ICMP);
  if (fd < 0) return -errno;
  if (connect(fd, (struct sockaddr *)&peer, sizeof(peer)) < 0) {
    int err = errno; close(fd); return -err;
  }
  struct sockaddr_in local = {0};
  socklen_t len = sizeof(local);
  if (getsockname(fd, (struct sockaddr *)&local, &len) < 0) {
    int err = errno; close(fd); return -err;
  }
  if (len < sizeof(local) || local.sin_family != AF_INET) { close(fd); return -EIO; }
  *identifier = ntohs(local.sin_port);
  return fd;
}

int openlepus_echo_send(int fd, const unsigned char *data, int length) {
  ssize_t n = send(fd, data, length, MSG_DONTWAIT);
  if (n < 0) return -errno;
  return n == length ? 0 : -EIO;
}

// Confirm the source independently of the connected-socket filter.
int openlepus_echo_receive(int fd, unsigned char *data, int capacity, int *truncated,
                           const char *target) {
  struct sockaddr_in sender = {0};
  struct in_addr peer;
  if (inet_pton(AF_INET, target, &peer) != 1) return -EINVAL;
  struct iovec iov = {.iov_base = data, .iov_len = (size_t)capacity};
  struct msghdr msg = {.msg_name = &sender, .msg_namelen = sizeof(sender),
                       .msg_iov = &iov, .msg_iovlen = 1};
  ssize_t n = recvmsg(fd, &msg, MSG_DONTWAIT | MSG_TRUNC);
  if (n < 0) return -errno;
  if (msg.msg_namelen < sizeof(sender) || sender.sin_family != AF_INET ||
      sender.sin_addr.s_addr != peer.s_addr) return -EBADMSG;
  *truncated = (msg.msg_flags & MSG_TRUNC) != 0 || n > capacity;
  return n > capacity ? capacity : (int)n;
}
