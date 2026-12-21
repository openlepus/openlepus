// Five isolated Ethernet peers. QEMU socket backends prefix frames with
// a big-endian byte count. No socket connects to the host network.
#include <arpa/inet.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

enum { N = 5 };
static int peers[N][2];
static unsigned stats[N][5];

// Size excludes the optional VLAN header and the QEMU length prefix.
static int encode(unsigned char *frame, int port, int from, int to, int size,
                  int tag) {
  int extra = tag < 0 ? 0 : 4;
  uint32_t length = htonl(size + extra);
  memcpy(frame, &length, 4);
  frame[4] = frame[10] = 2;
  frame[9] = to;
  frame[15] = from;
  if (to == 255)
    memset(frame + 4, 255, 6);
  if (to == 254)
    frame[4] = 1;
  if (extra) {
    frame[16] = 0x81;
    frame[17] = 0;
    frame[18] = tag >> 8;
    frame[19] = tag;
  }
  frame[16 + extra] = 0x88;
  frame[17 + extra] = 0xb5;
  for (int i = 18; i < size + 4; i++)
    frame[i + extra] = i + from + port;
  return size + extra + 4;
}

static int check_line(FILE *uart, const char *expected) {
  char line[512];
  if (!fgets(line, sizeof(line), uart))
    return 0;
  fputs(line, stdout);
  line[strcspn(line, "\r\n")] = 0;
  if (strcmp(line, expected)) {
    fprintf(stderr, "Expected %s\n", expected);
    return 0;
  }
  return 1;
}

static int packet(FILE *uart, int port, int from, int to, int size,
                  int input_tag, int mask, int tagged, int output_tag,
                  int admitted) {
  unsigned char frame[1522] = {0}, copy[1522];
  int len = encode(frame, port, from, to, size, input_tag);
  if (send(peers[port - 1][0], frame, len, MSG_NOSIGNAL) != len)
    return 0;
  unsigned *in = stats[port - 1];
  if (admitted) {
    in[0]++;
    in[2] += len - 4;
  }
  if (!mask)
    in[4]++;
  for (int i = 0; i < N; i++) {
    if (mask & (1 << i)) {
      stats[i][1]++;
      stats[i][3] += size + ((tagged & (1 << i)) ? 4 : 0);
    }
  }
  char expected[512];
  int used =
      snprintf(expected, sizeof(expected), "P4 in=%d mask=%d", port, mask);
  for (int i = 0; i < N; i++)
    for (int j = 0; j < 5; j++)
      used += snprintf(expected + used, sizeof(expected) - used, " %u",
                       stats[i][j]);
  if (!check_line(uart, expected))
    return 0;
  struct pollfd check[N];
  for (int i = 0; i < N; i++) {
    int fd = peers[i][0];
    check[i] = (struct pollfd){.fd = fd, .events = POLLIN};
    if (mask & (1 << i)) {
      int tag = (tagged & (1 << i)) ? output_tag : -1;
      len = encode(frame, port, from, to, size, tag);
      if (recv(fd, copy, len, MSG_WAITALL) != len || memcmp(frame, copy, len)) {
        fprintf(stderr, "Incorrect copy on port %d\n", i + 1);
        return 0;
      }
    }
  }
  return poll(check, N, 60) == 0;
}

static int exchange(FILE *uart, int port, int from, int to, int size,
                    int mask) {
  return packet(uart, port, from, to, size, -1, mask, 0, -1, 1);
}

static int configure(FILE *uart, char cmd) {
  char expected[32];
  snprintf(expected, sizeof(expected), "P4 profile=%c", cmd);
  return send(fileno(uart), &cmd, 1, MSG_NOSIGNAL) == 1 &&
         check_line(uart, expected);
}

static int vlans(FILE *u) {
  // port, source, destination, base length, input tag, expected mask,
  // tagged subset, expected tag, admitted
  return configure(u, 'V') && packet(u, 1, 30, 255, 1514, -1, 26, 16, 10, 1) &&
         packet(u, 3, 30, 255, 64, -1, 24, 24, 20, 1) &&
         // The same MAC lives on different ports in the two VLANs.
         packet(u, 5, 31, 30, 1514, 10, 1, 0, -1, 1) &&
         packet(u, 5, 31, 30, 64, 20, 4, 0, -1, 1) &&
         packet(u, 4, 32, 30, 64, -1, 1, 0, -1, 1) &&
         packet(u, 5, 31, 255, 64, 0xb014, 12, 8, 0xb014, 1) &&
         packet(u, 5, 31, 255, 64, 10, 11, 0, -1, 1) &&
         // Reject foreign VLAN, access tag and untagged traffic on tagged-only
         // trunk.
         packet(u, 5, 33, 255, 64, 30, 0, 0, -1, 0) &&
         packet(u, 1, 33, 255, 64, 10, 0, 0, -1, 0) &&
         packet(u, 5, 33, 255, 64, -1, 0, 0, -1, 0) && configure(u, 'I') &&
         packet(u, 1, 30, 255, 64, -1, 24, 16, 10, 1) &&
         packet(u, 2, 34, 30, 64, -1, 0, 0, -1, 1) &&
         packet(u, 1, 30, 34, 64, -1, 0, 0, -1, 1) &&
         packet(u, 4, 32, 34, 64, -1, 2, 0, -1, 1) && configure(u, 'D') &&
         packet(u, 2, 34, 255, 64, -1, 0, 0, -1, 0) &&
         packet(u, 4, 32, 34, 64, -1, 17, 16, 10, 1) && configure(u, 'E') &&
         packet(u, 4, 32, 34, 64, -1, 19, 16, 10, 1) &&
         packet(u, 2, 34, 32, 64, -1, 8, 0, -1, 1) &&
         packet(u, 4, 32, 34, 64, -1, 2, 0, -1, 1) &&
         packet(u, 1, 30, 34, 64, -1, 0, 0, -1, 1) &&
         packet(u, 5, 34, 255, 64, 4095, 0, 0, -1, 0) &&
         packet(u, 4, 32, 34, 64, -1, 2, 0, -1, 1);
}
static int run(FILE *uart) {
  char line[256];
  while (fgets(line, sizeof(line), uart)) {
    fputs(line, stdout);
    if (strstr(line, "FAIL"))
      return 0;
    if (!strstr(line, "P3 ready"))
      continue;
    if (!exchange(uart, 1, 10, 11, 60, 30) ||   // unknown
        !exchange(uart, 2, 11, 10, 1514, 1) ||  // learned reply
        !exchange(uart, 3, 12, 255, 128, 27) || // broadcast
        !exchange(uart, 4, 13, 254, 80, 23) ||  // multicast
        !exchange(uart, 5, 14, 12, 96, 4) ||
        !exchange(uart, 5, 15, 14, 60, 0) || // same segment
        !exchange(uart, 4, 10, 11, 60, 2) || // move 10 from 1 to 4
        !exchange(uart, 2, 11, 10, 60, 8))
      return 0;
    sleep(4);
    if (!exchange(uart, 2, 11, 10, 60, 29))
      return 0; // expired
    for (int i = 0; i < N; ++i)
      if (!exchange(uart, i + 1, 20 + i, 255, 64, 31 ^ (1 << i)))
        return 0;
    for (int i = 0; i < N; ++i)
      for (int j = 0; j < N; ++j)
        if (i != j && !exchange(uart, i + 1, 20 + i, 20 + j, 128, 1 << j))
          return 0;
    return vlans(uart);
  }
  return 0;
}

int main(int argc, char **argv) {
  setbuf(stdout, NULL);
  int uart[2];
  if (argc != 2 || socketpair(AF_UNIX, SOCK_STREAM, 0, uart))
    return 2;
  for (int i = 0; i < N; i++)
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, peers[i]))
      return 2;
  pid_t pid = fork();
  if (pid < 0)
    return 2;
  if (!pid) {
    close(uart[0]);
    dup2(uart[1], STDOUT_FILENO);
    dup2(uart[1], STDIN_FILENO);
    close(uart[1]);
    char *args[48] = {"qemu-system-aarch64",
                      "-machine",
                      "virt,secure=on,gic-version=3",
                      "-cpu",
                      "cortex-a53",
                      "-display",
                      "none",
                      "-serial",
                      "stdio",
                      "-monitor",
                      "none",
                      "-global",
                      "virtio-mmio.force-legacy=false",
                      "-kernel",
                      argv[1]};
    char net[N][64], dev[N][128];
    int next = 0;
    while (args[next])
      next++;
    for (int i = 0; i < N; i++) {
      close(peers[i][0]);
      snprintf(net[i], sizeof(net[i]), "socket,id=p%d,fd=%d", i, peers[i][1]);
      snprintf(dev[i], sizeof(dev[i]),
               "virtio-net-device,bus=virtio-mmio-bus.%d,netdev=p%d", i + 1, i);
      args[next++] = "-netdev";
      args[next++] = net[i];
      args[next++] = "-device";
      args[next++] = dev[i];
    }
    args[next++] = "-netdev";
    args[next++] = "user,id=mgmt,restrict=on";
    args[next++] = "-device";
    args[next++] = "virtio-net-device,bus=virtio-mmio-bus.6,netdev=mgmt,mac=02:"
                   "00:00:00:00:06";
    execvp(args[0], args);
    _exit(127);
  }
  for (int i = 0; i < N; i++)
    close(peers[i][1]);
  close(uart[1]);
  FILE *serial = fdopen(uart[0], "r");
  int passed = serial && run(serial);
  kill(pid, SIGTERM);
  waitpid(pid, NULL, 0);
  return passed ? 0 : 1;
}
