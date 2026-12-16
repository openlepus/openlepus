#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <netinet/ip.h>
#include <netinet/udp.h>
#include <netpacket/packet.h>
#include <stdint.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <unistd.h>

// Radio dnsmasq also uses UDP 67. Own the LAN lease table independently
// of the shared port, for the entire lifetime of the listener and writer.
int openlepus_dhcp_claim(void) {
  int fd = open("/run/dhcp.lock", O_CREAT | O_RDWR | O_CLOEXEC, 0600);
  if (fd < 0)
    return -1;
  if (!flock(fd, LOCK_EX | LOCK_NB))
    return fd;
  close(fd);
  return -1;
}

// Restrict ingress before reading any application data. Discard datagrams
// queued during bind and fail closed if the queue cannot drain.
int openlepus_dhcp_link(int fd, const char *name) {
  int yes = 1;
  if (setsockopt(fd, SOL_SOCKET, SO_BINDTODEVICE, name, strlen(name) + 1) ||
      setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes)))
    return -1;
  char discard;
  for (int i = 0; i < 256; i++) {
    if (recv(fd, &discard, 1, MSG_DONTWAIT) < 0)
      return errno == EAGAIN ? (int)if_nametoindex(name) : -1;
  }
  return -1;
}

// RFC 2131 section 4.1 permits unicast to yiaddr and chaddr before the
// client can answer ARP. A send-only packet socket on this LAN delivers
// the datagram without changing the neighbour table. Linux supplies L2.
int openlepus_dhcp_output(void) {
  return socket(AF_PACKET, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
}

int openlepus_dhcp_deliver(int fd, int link, uint32_t server, uint32_t dest,
                           const uint8_t *mac, const uint8_t *data, int size) {
  if (link <= 0 || size < 240 || size > 1472)
    return 0;
  struct sockaddr_ll peer = {.sll_family = AF_PACKET,
                             .sll_protocol = htons(0x0800),
                             .sll_ifindex = link,
                             .sll_halen = 6};
  memcpy(peer.sll_addr, mac, 6);
  struct iphdr ip = {.version = 4,
                     .ihl = 5,
                     .ttl = 64,
                     .protocol = IPPROTO_UDP,
                     .tot_len = htons(28 + size),
                     .frag_off = htons(0x4000),
                     .saddr = htonl(server),
                     .daddr = htonl(dest)};
  const uint8_t *p = (const uint8_t *)&ip;
  unsigned sum = 0;
  for (size_t i = 0; i < sizeof(ip); i += 2)
    sum += (p[i] << 8) | p[i + 1];
  while (sum >> 16)
    sum = (sum & 65535) + (sum >> 16);
  ip.check = htons((uint16_t)~sum);
  struct udphdr udp = {
      .source = htons(67), .dest = htons(68), .len = htons(8 + size)};
  struct iovec parts[] = {
      {&ip, sizeof(ip)}, {&udp, sizeof(udp)}, {(void *)data, size}};
  struct msghdr msg = {.msg_name = &peer,
                       .msg_namelen = sizeof(peer),
                       .msg_iov = parts,
                       .msg_iovlen = 3};
  return sendmsg(fd, &msg, MSG_DONTWAIT) == 28 + size;
}

int openlepus_dhcp_ready(void) { return write(1, "1", 1) == 1; }
