// Independent IPv4 wire peer for the isolated QEMU lab. No host interface
// changes.
#include <arpa/inet.h>
#include <assert.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

enum { LAN = 1, WAN = 2 };
#define GW 0xc0000201u
#define ISP 0xc6336401u
#define OUT 0xc633640au
#define REMOTE 0xc6336402u
typedef unsigned char byte;
static int setup;
static int fd;
static byte tx[1501], rx[1501], dh[300];
static byte *ip = rx + 1, *body = rx + 29;
static int len;
static void put16(byte *p, unsigned x) {
  p[0] = x >> 8;
  p[1] = x;
}
static void put32(byte *p, unsigned x) {
  put16(p, x >> 16);
  put16(p + 2, x);
}
static unsigned get16(const byte *p) { return p[0] * 256 + p[1]; }
static unsigned get32(const byte *p) { return (get16(p) << 16) + get16(p + 2); }
static unsigned sum(const byte *p, int n, unsigned v) {
  while (n > 1) {
    v += get16(p);
    p += 2;
    n -= 2;
  }
  if (n)
    v += p[0] << 8;
  while (v >> 16)
    v = (v & 65535) + (v >> 16);
  return v;
}
static void send_ip(int side, unsigned src, unsigned dst, unsigned sport,
                    unsigned dport, const byte *data, int n) {
  byte *p = tx + 1;
  tx[0] = side;
  memset(p, 0, 28);
  p[0] = 0x45;
  p[8] = 64;
  p[9] = 17;
  put16(p + 2, n + 28);
  put32(p + 12, src);
  put32(p + 16, dst);
  put16(p + 10, 65535 - sum(p, 20, 0));
  put16(p + 20, sport);
  put16(p + 22, dport);
  put16(p + 24, n + 8);
  memcpy(p + 28, data, n);
  unsigned c = 65535 - sum(p + 20, 8 + n, sum(p + 12, 8, 17 + n + 8));
  put16(p + 26, c ? c : 65535);
  uint16_t size = htons(n + 29);
  assert(send(fd, &size, 2, 0) == 2);
  assert(send(fd, tx, n + 29, 0) == n + 29);
}
static int pending(int ms) {
  struct pollfd s = {.fd = fd, .events = POLLIN};
  return poll(&s, 1, ms) > 0;
}
static void read_ip(int side, int ms) {
  assert(pending(ms));
  uint16_t size;
  assert(recv(fd, &size, 2, MSG_WAITALL) == 2);
  assert(ntohs(size) <= sizeof(rx));
  len = recv(fd, rx, ntohs(size), MSG_WAITALL) - 29;
  assert(len >= 0 && rx[0] == side && ip[0] == 0x45 && ip[9] == 17 &&
         get16(ip + 2) == (unsigned)len + 28);
  assert(sum(ip, 20, 0) == 65535 && get16(ip + 24) == (unsigned)len + 8);
  assert(!get16(ip + 26) ||
         sum(ip + 20, len + 8, sum(ip + 12, 8, 17 + len + 8)) == 65535);
}
// One TCP handshake round trip on the same isolated virtual links.
static void send_syn(int side, unsigned client, unsigned mapped) {
  byte *p = tx + 1;
  tx[0] = side;
  memset(p, 0, 40);
  p[0] = 0x45;
  p[8] = 64;
  p[9] = 6;
  put16(p + 2, 40);
  put32(p + 12, side == LAN ? client : REMOTE);
  put32(p + 16, side == LAN ? REMOTE : OUT);
  put16(p + 10, 65535 - sum(p, 20, 0));
  put16(p + 20, side == LAN ? 12000 : 443);
  put16(p + 22, side == LAN ? 443 : mapped);
  put32(p + 24, side == LAN ? 10 : 20);
  put32(p + 28, side == LAN ? 0 : 11);
  p[32] = 0x50;
  p[33] = side == LAN ? 2 : 18;
  put16(p + 34, 4096);
  put16(p + 36, 65535 - sum(p + 20, 20, sum(p + 12, 8, 26)));
  uint16_t size = htons(41);
  assert(send(fd, &size, 2, 0) == 2 && send(fd, tx, 41, 0) == 41);
}

static unsigned syn(int side, unsigned client, unsigned mapped) {
  send_syn(side, client, mapped);
  uint16_t size;
  assert(pending(1200));
  assert(recv(fd, &size, 2, MSG_WAITALL) == 2 && ntohs(size) == 41);
  assert(recv(fd, rx, 41, MSG_WAITALL) == 41);
  assert(rx[0] == (side == LAN ? WAN : LAN) && ip[9] == 6 && ip[8] == 63);
  assert(sum(ip, 20, 0) == 65535 && ip[33] == (side == LAN ? 2 : 18));
  assert(sum(ip + 20, 20, sum(ip + 12, 8, 26)) == 65535);
  if (side == LAN) {
    assert(get32(ip + 12) == OUT && get32(ip + 16) == REMOTE &&
           get16(ip + 22) == 443 && get16(ip + 20) >= 49152);
    return get16(ip + 20);
  }
  assert(get32(ip + 12) == REMOTE && get32(ip + 16) == client &&
         get16(ip + 20) == 443 && get16(ip + 22) == 12000);
  return 0;
}

static unsigned option(int id) {
  assert(len >= 240 && get32(body + 236) == 0x63825363);
  for (int i = 240; i < len && body[i] != 255;) {
    int k = body[i++];
    if (!k)
      continue;
    assert(i < len);
    int n = body[i++];
    assert(i + n <= len);
    if (k == id) {
      assert(n == 1 || n == 4);
      return n == 1 ? body[i] : get32(body + i);
    }
    i += n;
  }
  return 0;
}
static int begin(int kind, int client, unsigned xid) {
  memset(dh, 0, sizeof(dh));
  dh[0] = client ? 1 : 2;
  dh[1] = 1;
  dh[2] = 6;
  put32(dh + 4, xid);
  dh[10] = 128;
  dh[28] = 2;
  dh[33] = client ? client : 2;
  put32(dh + 236, 0x63825363);
  dh[240] = 53;
  dh[241] = 1;
  dh[242] = kind;
  return 243;
}
static int opt(int i, int k, unsigned value) {
  dh[i] = k;
  dh[i + 1] = 4;
  put32(dh + i + 2, value);
  return i + 6;
}
static void isp(int kind, unsigned xid) {
  int i = begin(kind, 0, xid);
  put32(dh + 16, OUT);
  i = opt(i, 54, ISP);
  i = opt(i, 1, 0xffffff00u);
  i = opt(i, 3, ISP);
  i = opt(i, 51, 8);
  dh[i] = 255;
  send_ip(WAN, ISP, 0xffffffffu, 67, 68, dh, sizeof(dh));
}
static unsigned acquire(int client) {
  unsigned xid = 0x34567000u + client, addr = 0;
  for (int k = 1; k <= 3; k += 2) {
    int i = begin(k, client, xid);
    if (k == 3) {
      i = opt(i, 50, addr);
      i = opt(i, 54, GW);
    }
    // Exercise the lease view with and without DHCP option 12.
    if (client == 11) {
      dh[i++] = 12;
      dh[i++] = 7;
      memcpy(dh + i, "lab-one", 7);
      i += 7;
    }
    dh[i++] = 55;
    dh[i++] = 3;
    dh[i++] = 1;
    dh[i++] = 3;
    dh[i++] = 6;
    dh[i] = 255;
    if (setup) {
      send_ip(WAN, 0, 0xffffffffu, 68, 67, dh, sizeof(dh));
      send_ip(3, 0, 0xffffffffu, 68, 67, dh, sizeof(dh));
      assert(!pending(250));
    }
    send_ip(LAN, 0, 0xffffffffu, 68, 67, dh, sizeof(dh));
    read_ip(LAN, 1800);
    assert(get16(ip + 20) == 67 && get16(ip + 22) == 68 &&
           get32(body + 4) == xid);
    assert(option(53) == (k == 1 ? 2 : 5) && option(54) == GW);
    if (k == 1)
      addr = get32(body + 16);
    assert(addr >= GW + 99 && addr <= GW + 102 && get32(body + 16) == addr);
    assert(option(3) == (setup ? 0 : GW) && option(6) == GW &&
           option(51) == 60);
  }
  printf("LAN DHCP client %d ACK 192.0.2.%u DNS=192.0.2.1 lease=60s\n", client,
         addr & 255);
  return addr;
}
static void dns(unsigned addr) {
  const byte query[] = {0x23, 0x45, 1,   0,   0,   1,   0,   0,   0,   0,   0,
                        0,    9,    'o', 'p', 'e', 'n', 'l', 'e', 'p', 'u', 's',
                        4,    'p',  'l', 'u', 'g', 0,   0,   1,   0,   1};
  if (setup) {
    send_ip(WAN, addr, GW, 42000, 53, query, sizeof(query));
    assert(!pending(250));
  }
  send_ip(LAN, addr, GW, 42000, 53, query, sizeof(query));
  read_ip(LAN, 1500);
  assert(get32(ip + 12) == GW && get32(ip + 16) == addr &&
         get16(ip + 20) == 53 && get16(ip + 22) == 42000);
  assert(len >= 43 && get16(body) == 0x2345 && (body[2] & 128) &&
         get16(body + 6) == 1 && get32(body + len - 4) == GW);
  puts("DNS openlepus.plug A 192.0.2.1 OK");
}
static unsigned mapping(unsigned addr) {
  send_ip(LAN, addr, REMOTE, 12000, 9000, (byte *)"ping", 4);
  read_ip(WAN, 1600);
  assert(get32(ip + 12) == OUT && get32(ip + 16) == REMOTE &&
         get16(ip + 22) == 9000 && ip[8] == 63 && len == 4 &&
         !memcmp(body, "ping", 4));
  printf("NAT 192.0.2.%u:12000 -> 198.51.100.10:%u\n", addr & 255,
         get16(ip + 20));
  return get16(ip + 20);
}
static void reverse(unsigned port, unsigned addr) {
  send_ip(WAN, REMOTE, OUT, 9000, port, (byte *)"pong", 4);
  read_ip(LAN, 1600);
  assert(get32(ip + 12) == REMOTE && get32(ip + 16) == addr &&
         get16(ip + 22) == 12000 && ip[8] == 63 && len == 4 &&
         !memcmp(body, "pong", 4));
}
int main(int argc, char **argv) {
  assert(argc == 2);
  setup = !strcmp(argv[1], "SETUP");
  assert(setup || !strcmp(argv[1], "ROUTER"));
  setbuf(stdout, NULL);
  fd = socket(AF_INET, SOCK_STREAM, 0);
  assert(fd >= 0);
  struct sockaddr_in endpoint = {.sin_family = AF_INET,
                                 .sin_port = htons(19070),
                                 .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  assert(!connect(fd, (void *)&endpoint, sizeof(endpoint)));
  assert(send(fd, "\0\1\0", 3, 0) == 3);
  if (setup) {
    assert(!pending(350));
    // Keep the HTTP parser waiting across DHCP and DNS, then complete
    // that same request. A blocking read would stall both services.
    int web = socket(AF_INET, SOCK_STREAM, 0);
    endpoint.sin_port = htons(18184);
    assert(web >= 0 && !connect(web, (void *)&endpoint, sizeof(endpoint)));
    const char request[] = "GET /leases HTTP/1.1\r\nHost: localhost\r\n";
    assert(send(web, request, sizeof(request) - 1, 0) == sizeof(request) - 1);
    unsigned addr = acquire(1);
    dns(addr);
    assert(send(web, "\r\n", 2, 0) == 2);
    char response[2048] = {0};
    int n = recv(web, response, sizeof(response) - 1, MSG_WAITALL);
    assert(n > 0 && !strncmp(response, "HTTP/1.1 200 ", 13));
    char bound[48];
    snprintf(bound, sizeof(bound), "\"ip\":\"192.0.2.%u\"", addr & 255);
    assert(strstr(response, bound));
    close(web);
    puts("Fragmented HTTP request observed the new lease");
    send_ip(LAN, addr, REMOTE, 12000, 9000, (byte *)"ping", 4);
    assert(!pending(350));
    puts("Setup isolation OK: no uplink client, wrong-link replies, gateway or "
         "forwarding");
    return 0;
  }
  read_ip(WAN, 3500);
  assert(option(53) == 1 && get16(ip + 20) == 68 && get16(ip + 22) == 67);
  unsigned xid = get32(body + 4);
  isp(2, xid);
  read_ip(WAN, 1800);
  assert(option(53) == 3 && option(50) == OUT && option(54) == ISP &&
         get32(body + 4) == xid);
  isp(5, xid);
  puts("WAN DHCP Discover/Offer/Request/ACK");
  unsigned a = acquire(11), b = acquire(12);
  assert(a != b);
  dns(a);
  unsigned pa = mapping(a), pb = mapping(b);
  assert(pa != pb);
  reverse(pb, b);
  reverse(pa, a);
  puts("Reverse delivery OK");
  unsigned live = syn(LAN, a, 0), half_open = syn(LAN, b, 0);
  assert(live != half_open);
  syn(WAN, a, live);
  puts("TCP SYN and reverse SYN-ACK checksums PASS");
  read_ip(WAN, 5500);
  assert(option(53) == 3 && get32(body + 12) == OUT && get32(ip + 16) == ISP);
  isp(5, get32(body + 4));
  puts("WAN renewal ACK sent");
  read_ip(WAN, 5500);
  assert(option(53) == 3 && get32(ip + 16) == ISP);
  // Two renewal intervals have passed. The first mapping saw a SYN-ACK,
  // while the second never got a reply. A late SYN-ACK must stay on WAN.
  syn(WAN, a, live);
  send_syn(WAN, b, half_open);
  if (pending(350)) {
    uint16_t size;
    assert(recv(fd, &size, 2, MSG_WAITALL) == 2 && ntohs(size) == 41);
    assert(recv(fd, rx, 41, MSG_WAITALL) == 41);
    assert(rx[0] == WAN && ip[9] == 6 && (ip[33] & 4) &&
           get32(ip + 16) == REMOTE && get16(ip + 20) == half_open);
  }
  puts("Half-open TCP expired while answered mapping survived");
  read_ip(WAN, 4300);
  assert(option(53) == 3 && get32(ip + 16) == 0xffffffffu);
  read_ip(WAN, 2500);
  assert(option(53) == 1);
  xid = get32(body + 4);
  send_ip(LAN, a, REMOTE, 12000, 9000, (byte *)"ping", 4);
  assert(!pending(250));
  dns(a);
  puts("WAN renewal, rebind, expiry, NAT stop and offline DNS PASS");
  isp(2, xid);
  read_ip(WAN, 1500);
  assert(option(53) == 3 && get32(body + 4) == xid);
  isp(5, xid);
  send_ip(WAN, REMOTE, OUT, 9000, pa, (byte *)"pong", 4);
  if (pending(500)) {
    uint16_t size;
    assert(recv(fd, &size, 2, MSG_WAITALL) == 2);
    int n = ntohs(size);
    assert(n >= 57 && n <= (int)sizeof(rx));
    assert(recv(fd, rx, n, MSG_WAITALL) == n);
    printf("Stale reply result link=%u protocol=%u type=%u code=%u\n", rx[0],
           ip[9], ip[20], ip[21]);
    assert(rx[0] == WAN && ip[9] == 1 && ip[20] == 3 && ip[21] == 3 &&
           get32(ip + 16) == REMOTE);
    assert(get16(ip + 50) == pa && sum(ip + 20, n - 21, 0) == 65535);
    assert(!pending(250));
  }
  reverse(mapping(a), a);
  puts("Reacquisition, old mapping cleared, new flow PASS");
}
