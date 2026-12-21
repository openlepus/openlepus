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
static unsigned rx[N], tx[N];

static int exchange(FILE *uart, int port, unsigned char from, unsigned char to,
                    int size, int mask) {
  unsigned char frame[1518] = {0}, copy[1518];
  uint32_t length = htonl(size);
  memcpy(frame, &length, 4);
  frame[4] = frame[10] = 2;
  frame[9] = to;
  frame[15] = from;
  if (to == 255)
    memset(frame + 4, 255, 6);
  if (to == 254)
    frame[4] = 1;
  frame[16] = 0x88;
  frame[17] = 0xb5;
  for (int i = 18; i < size + 4; i++)
    frame[i] = i + from + port;
  if (send(peers[port - 1][0], frame, size + 4, MSG_NOSIGNAL) != size + 4)
    return 0;

  char line[256], expected[128];
  rx[port - 1]++;
  snprintf(expected, sizeof(expected), "P3 in=%d mask=%d rx=%u tx=%u", port,
           mask, rx[port - 1], tx[port - 1]);
  if (!fgets(line, sizeof(line), uart))
    return 0;
  fputs(line, stdout);
  line[strcspn(line, "\r\n")] = 0;
  if (strcmp(line, expected)) {
    fprintf(stderr, "Expected %s\n", expected);
    return 0;
  }
  struct pollfd check[N];
  for (int i = 0; i < N; ++i) {
    int fd = peers[i][0];
    check[i] = (struct pollfd){.fd = fd, .events = POLLIN};
    if (mask & (1 << i)) {
      tx[i]++;
      if (recv(fd, copy, size + 4, MSG_WAITALL) != size + 4 ||
          memcmp(frame, copy, size + 4))
        return 0;
    }
  }
  // Includes the sender, non-targets and any duplicate copies.
  return poll(check, N, 60) == 0;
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
    return 1;
  }
  return 0;
}

int main(int argc, char **argv) {
  setbuf(stdout, NULL);
  int uart[2];
  if (argc != 2 || pipe(uart))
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
