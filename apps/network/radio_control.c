#include <errno.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

// Pathname sockets let the simulated station answer across its network
// namespace. Never remove a path unless this call successfully bound it.
int openlepus_radio_connect(const char *local, const char *remote) {
  struct sockaddr_un address = { .sun_family = AF_UNIX };
  if (strlen(local) >= sizeof(address.sun_path) ||
      strlen(remote) >= sizeof(address.sun_path)) return -ENAMETOOLONG;
  int fd = socket(AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
  if (fd < 0) return -errno;
  strcpy(address.sun_path, local);
  if (bind(fd, (struct sockaddr *)&address, sizeof(address))) {
    int error = errno;
    close(fd);
    return -error;
  }
  strcpy(address.sun_path, remote);
  if (connect(fd, (struct sockaddr *)&address, sizeof(address))) {
    int error = errno;
    close(fd);
    unlink(local);
    return -error;
  }
  return fd;
}
