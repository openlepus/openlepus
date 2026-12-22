#include <poll.h>
#include "ipc.c"
int main(int argc, char **argv) {
  if (argc != 3 || (strcmp(argv[2], "2") && strcmp(argv[2], "3")))
    return 2;
  role = atoi(argv[1]);
  int svc = atoi(argv[2]);
  if (role && drop_priv())
    return 3;
  int fd = channel();
  const struct sockaddr_un *p = &endpoints[svc];
  if (connect(fd, (const struct sockaddr *)p, sizeof *p)) {
    perror("connect");
    return 1;
  }
  if (svc == 3)
    write(fd, "S", 1);
  struct pollfd f = {.fd = fd, .events = POLLIN};
  int ret = poll(&f, 1, 800);
  char buf[64];
  int n = read(fd, buf, sizeof buf);
  printf("probe uid=%d pid=%d target=%d poll=%d read=%d error=%d\n", getuid(),
         getpid(), svc, ret, n, errno);
  return !(ret == 1 && n <= 0);
}
