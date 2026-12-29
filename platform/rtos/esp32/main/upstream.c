// One connected UDP descriptor per pending query, owned by the device pump.
#include "esp_netif.h"
#include "lwip/sockets.h"
#include <unistd.h>

extern esp_netif_t *management_netif(void);

uint32_t upstream_address(void) {
  esp_netif_t *sta = management_netif();
  esp_netif_dns_info_t dns = {0};
  if (!esp_netif_is_netif_up(sta) ||
      esp_netif_get_dns_info(sta, ESP_NETIF_DNS_MAIN, &dns) != ESP_OK ||
      dns.ip.type != ESP_IPADDR_TYPE_V4)
    return 0;
  uint32_t ip = ntohl(dns.ip.u_addr.ip4.addr);
  if (!(ip >> 24) || (ip >> 24) == 127 || (ip >> 8) == 0xc00002 ||
      ip >= 0xe0000000U)
    return 0;
  return ip;
}

int upstream_open(uint32_t ip, const uint8_t *data, int len) {
  struct ifreq dev = {0};
  if (!ip || ip != upstream_address() ||
      esp_netif_get_netif_impl_name(management_netif(), dev.ifr_name) !=
          ESP_OK ||
      !dev.ifr_name[0])
    return -1;
  struct sockaddr_in addr = {.sin_family = AF_INET,
                             .sin_port = htons(53),
                             .sin_addr.s_addr = htonl(ip)};
  int fd = socket(AF_INET, SOCK_DGRAM, 0);
  if (fd < 0)
    return -1;
  if (setsockopt(fd, SOL_SOCKET, SO_BINDTODEVICE, &dev, sizeof(dev)) ||
      connect(fd, (struct sockaddr *)&addr, sizeof(addr)) ||
      send(fd, data, len, MSG_DONTWAIT) != len) {
    close(fd);
    return -1;
  }
  return fd;
}

int upstream_read(int fd, uint8_t *data) {
  int n = recv(fd, data, 1473, MSG_DONTWAIT);
  return n > 0 && n <= 1472 ? n : 0;
}

void upstream_close(int fd) { close(fd); }
