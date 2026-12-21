#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <string.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

// This address is a local capability, not a service selector. The lock and
// socket both stay in the root-owned, non-writable /run directory.
struct control_address { const char *path, *lock, *socket; };
static const struct control_address addresses[] = {
  {"/run/lepus-network-control.sock", "lepus-network-control.lock", "lepus-network-control.sock"},
  {"/run/lepus-supervisor-control.sock", "lepus-supervisor-control.lock", "lepus-supervisor-control.sock"},
};
static const struct control_address *address_for(int endpoint) {
  return endpoint >= 0 && (unsigned)endpoint < sizeof addresses / sizeof addresses[0]
    ? &addresses[endpoint] : NULL;
}

int lepus_control_peer_pid(int fd) {
  struct ucred peer;
  socklen_t length = sizeof peer;
  if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &length) ||
      length != sizeof peer || peer.pid <= 0 || peer.uid != 0) return -1;
  return peer.pid;
}

int lepus_control_peer_is(int fd, int uid) {
  struct ucred peer;
  socklen_t length = sizeof peer;
  return uid >= 0 && !getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &peer, &length) &&
         length == sizeof peer && peer.pid > 0 && peer.uid == (uid_t)uid;
}

// Returns the listening fd and its exclusive lock. A prior socket is removed
// only while holding that lock and only if it is a root-owned socket.
int lepus_control_listen_for(int *pair, int endpoint) {
  pair[0] = pair[1] = -1;
  const struct control_address *address = address_for(endpoint);
  if (!address || geteuid() != 0) return 0;
  int dir = open("/run", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
  if (dir < 0) return 0;
  struct stat st;
  int lock = -1, fd = -1, bound = 0, ok = 0;
  if (fstat(dir, &st) || !S_ISDIR(st.st_mode) || st.st_uid ||
      (st.st_mode & 0022)) goto done;
  lock = openat(dir, address->lock, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0600);
  if (lock < 0 || fstat(lock, &st) || !S_ISREG(st.st_mode) || st.st_uid ||
      st.st_nlink != 1 || (st.st_mode & 0077) || flock(lock, LOCK_EX | LOCK_NB))
    goto done;
  if (!fstatat(dir, address->socket, &st, AT_SYMLINK_NOFOLLOW)) {
    if (!S_ISSOCK(st.st_mode) || st.st_uid || unlinkat(dir, address->socket, 0)) goto done;
  } else if (errno != ENOENT) goto done;
  fd = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0) goto done;
  struct sockaddr_un addr = { .sun_family = AF_UNIX };
  size_t length = strlen(address->path);
  if (length >= sizeof addr.sun_path) goto done;
  memcpy(addr.sun_path, address->path, length + 1);
  if (bind(fd, (struct sockaddr *)&addr, sizeof addr)) goto done;
  bound = 1;
  if (fchmodat(dir, address->socket, 0600, 0) || listen(fd, 4)) goto done;
  pair[0] = fd;
  pair[1] = lock;
  ok = 1;
done:
  if (!ok) {
    if (bound) unlinkat(dir, address->socket, 0);
    if (fd >= 0) close(fd);
    if (lock >= 0) close(lock);
  }
  close(dir);
  return ok;
}

// A non-root peer is closed before any request data is read. Negative errno
// preserves the distinction between an idle listener and a hard error.
int lepus_control_accept(int fd) {
  int peer = accept4(fd, NULL, NULL, SOCK_CLOEXEC | SOCK_NONBLOCK);
  if (peer < 0) return -errno;
  if (!lepus_control_peer_is(peer, 0)) {
    close(peer);
    return -EACCES;
  }
  return peer;
}

int lepus_control_connect_for(int endpoint) {
  const struct control_address *address = address_for(endpoint);
  if (!address) return -EINVAL;
  if (geteuid() != 0) return -EACCES;
  int fd = socket(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0) return -errno;
  struct sockaddr_un addr = { .sun_family = AF_UNIX };
  size_t length = strlen(address->path);
  if (length >= sizeof addr.sun_path) { close(fd); return -EINVAL; }
  memcpy(addr.sun_path, address->path, length + 1);
  if (connect(fd, (struct sockaddr *)&addr, sizeof addr)) {
    int error = errno;
    close(fd);
    return -error;
  }
  if (!lepus_control_peer_is(fd, 0)) {
    close(fd);
    return -EACCES;
  }
  return fd;
}

ssize_t lepus_control_read(int fd, void *buffer, size_t size) {
  ssize_t n = recv(fd, buffer, size, MSG_DONTWAIT | MSG_TRUNC);
  return n < 0 ? -errno : n;
}

ssize_t lepus_control_write(int fd, const void *buffer, size_t size) {
  ssize_t n = send(fd, buffer, size, MSG_DONTWAIT | MSG_NOSIGNAL);
  return n < 0 ? -errno : n;
}
