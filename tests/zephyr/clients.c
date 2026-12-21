// Two isolated Ethernet peers. QEMU socket backends prefix frames with
// a big-endian byte count. Neither socket connects to the host network.
#include <arpa/inet.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

static int exchange(int src, int dst, int from, int to, int size) {
  unsigned char tx[1518] = {0}, rx[1518];
  uint32_t length = htonl(size);
  memcpy(tx, &length, 4);
  tx[4] = tx[10] = 2;
  tx[9] = to;
  tx[15] = from;
  tx[16] = 0x88;
  tx[17] = 0xb5;
  for (int i = 18; i < size + 4; i++)
    tx[i] = i + from;
  if (send(src, tx, size + 4, MSG_NOSIGNAL) != size + 4)
    return 0;
  if (dst < 0)
    return 1;
  return recv(dst, rx, size + 4, MSG_WAITALL) == size + 4 &&
         !memcmp(tx, rx, size + 4);
}

int main(int argc, char **argv) {
  int a[2], b[2], uart[2];
  if (argc != 2 || socketpair(AF_UNIX, SOCK_STREAM, 0, a) ||
      socketpair(AF_UNIX, SOCK_STREAM, 0, b) || pipe(uart))
    return 2;
  pid_t pid = fork();
  if (pid < 0)
    return 2;
  if (!pid) {
    close(a[0]);
    close(b[0]);
    close(uart[0]);
    dup2(uart[1], STDOUT_FILENO);
    close(uart[1]);
    char left[64], right[64];
    snprintf(left, sizeof(left), "socket,id=a,fd=%d", a[1]);
    snprintf(right, sizeof(right), "socket,id=b,fd=%d", b[1]);
    execlp("qemu-system-aarch64", "qemu-system-aarch64", "-machine",
           "virt,secure=on,gic-version=3", "-cpu", "cortex-a53", "-display",
           "none", "-serial", "stdio", "-monitor", "none", "-global",
           "virtio-mmio.force-legacy=false", "-netdev", left, "-netdev", right,
           "-device", "virtio-net-device,bus=virtio-mmio-bus.1,netdev=a",
           "-device", "virtio-net-device,bus=virtio-mmio-bus.2,netdev=b",
           "-kernel", argv[1], NULL);
    _exit(127);
  }
  close(a[1]);
  close(b[1]);
  close(uart[1]);
  FILE *serial = fdopen(uart[0], "r");
  char line[256];
  int stage = 0;
  while (fgets(line, sizeof(line), serial)) {
    fputs(line, stdout);
    fflush(stdout);
    if (strstr(line, "FAIL"))
      break;
    if (!stage && strstr(line, "P0 Zephyr boot"))
      stage++;
    else if (stage == 1 && strstr(line, "P1 alloc="))
      stage++;
    else if (stage == 2 && strstr(line, "P2 ready")) {
      if (!exchange(a[0], -1, 10, 11, 80))
        break;
      stage++;
    } else if (stage == 3 && strstr(line, "P2 blocked")) {
      struct pollfd peer = {.fd = b[0], .events = POLLIN};
      if (poll(&peer, 1, 100) != 0)
        break;
      if (!exchange(a[0], b[0], 10, 11, 60))
        break;
      stage++;
    } else if (stage == 4 && strstr(line, "P2 A>B 60")) {
      if (!exchange(b[0], a[0], 11, 10, 1514))
        break;
      stage++;
    } else if (stage == 5 && strstr(line, "P2 B>A 1514")) {
      stage++;
      break;
    }
  }
  kill(pid, SIGTERM);
  waitpid(pid, NULL, 0);
  return stage == 6 ? 0 : 1;
}
