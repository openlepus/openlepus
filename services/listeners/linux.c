#include <stdint.h>
#include <arpa/inet.h>
#include <stdlib.h>
#include <string.h>

// Procfs formats each 32-bit address word in native host byte order.
int openlepus_socket_address(const char *input, int ipv6, char *output) {
  size_t expected = ipv6 ? 32 : 8;
  if (strlen(input) != expected) return -1;
  unsigned char address[16];
  for (size_t i = 0; i < expected; i += 8) {
    char part[9];
    for (int j = 0; j < 8; j++) {
      char c = input[i + j];
      if (!((c >= '0' && c <= '9') || (c >= 'A' && c <= 'F'))) return -1;
      part[j] = c;
    }
    part[8] = 0;
    uint32_t word = (uint32_t)strtoul(part, NULL, 16);
    memcpy(address + i / 2, &word, sizeof(word));
  }
  if (!inet_ntop(ipv6 ? AF_INET6 : AF_INET, address, output, 64)) return -1;
  return (int)strlen(output);
}
