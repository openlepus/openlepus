#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <moonbit.h>
#include <net/if.h>
#include <netpacket/packet.h>
#include <stdint.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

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

int openlepus_dhcp_deliver(int fd, int link, moonbit_bytes_t mac,
                           moonbit_bytes_t data) {
  if (Moonbit_array_length(mac) != 6)
    return 0;
  int size = Moonbit_array_length(data);
  struct sockaddr_ll peer = {.sll_family = AF_PACKET,
                             .sll_protocol = htons(0x0800),
                             .sll_ifindex = link,
                             .sll_halen = 6};
  memcpy(peer.sll_addr, mac, 6);
  return sendto(fd, data, size, MSG_DONTWAIT, (struct sockaddr *)&peer,
                sizeof(peer)) == size;
}
