// Linux router only. The controller and PID 1 replace these peers
// independently.
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/signalfd.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#define WORKER 65534
static const struct sockaddr_un endpoint = {.sun_family = AF_UNIX,
                                            .sun_path = "/run/lepus-web.sock"};
static int listener = -1, owner = -1;
static sigset_t original;
static struct stat published;
static int bound;

#ifndef SO_PEERPIDFD
#define SO_PEERPIDFD 77
#endif
#define MANAGER_LOCK "/run/lepus-web.lock"
#define WORKER_LOCK "/run/lepus-web.worker"

static int channel(void) {
  return socket(AF_UNIX, SOCK_STREAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
}

static int trusted_dir(void) {
  struct stat st;
  return !lstat("/run", &st) && S_ISDIR(st.st_mode) && !st.st_uid &&
         !(st.st_mode & 022);
}

// A record lock identifies the live process that took it while privileged.
// These are separate from the supervisor locks. Never open our own record a
// second time: closing any descriptor for that inode drops POSIX locks.
static int record(const char *path, int publish) {
  int flags = publish ? O_CREAT | O_RDWR : O_RDONLY;
  int fd = open(path, flags | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0600);
  if (fd < 0)
    return -1;
  struct stat st;
  struct flock lock = {.l_type = F_WRLCK, .l_whence = SEEK_SET};
  if (!fstat(fd, &st) && S_ISREG(st.st_mode) && !st.st_uid &&
      st.st_nlink == 1 && !(st.st_mode & 0022) &&
      (publish || (st.st_gid == WORKER && (st.st_mode & 07777) == 0640)) &&
      (!publish || (!fcntl(fd, F_SETLK, &lock) && !fchown(fd, 0, WORKER) &&
                    !fchmod(fd, 0640))))
    return fd;
  close(fd);
  return -1;
}

// Called once after binding to the LAN and before dropping privileges.
int web_register(const char *address) {
  if (!trusted_dir())
    return -1;
  int fd = record(WORKER_LOCK, 1);
  if (fd < 0)
    return -1;
  size_t n = strlen(address);
  if (n && n <= 15 && !ftruncate(fd, 0) && write(fd, address, n) == (ssize_t)n)
    return fd;
  close(fd);
  return -1;
}

void web_unregister(int fd) { close(fd); }

static int peer(int fd, int manager, const char *address) {
  struct ucred id;
  socklen_t size = sizeof id;
  unsigned expected = manager ? 0 : WORKER;
  if (getsockopt(fd, SOL_SOCKET, SO_PEERCRED, &id, &size) ||
      size != sizeof id || id.pid <= 1 || id.uid != expected ||
      id.gid != expected)
    return 0;
  int live;
  size = sizeof live;
  if (getsockopt(fd, SOL_SOCKET, SO_PEERPIDFD, &live, &size))
    return 0;
  int file = record(manager ? MANAGER_LOCK : WORKER_LOCK, 0);
  struct flock lock = {.l_type = F_RDLCK, .l_whence = SEEK_SET};
  struct pollfd watch = {.fd = live, .events = POLLIN};
  char lan[16];
  int ok =
      size == sizeof live && file >= 0 && !fcntl(file, F_GETLK, &lock) &&
      lock.l_type == F_WRLCK && lock.l_pid == id.pid &&
      (!address || (strlen(address) <= 15 &&
                    read(file, lan, sizeof lan) == (ssize_t)strlen(address) &&
                    !memcmp(lan, address, strlen(address)))) &&
      !poll(&watch, 1, 0);
  if (file >= 0)
    close(file);
  close(live);
  return ok;
}

int web_current(int fd, const char *address) { return peer(fd, 0, address); }

int web_connect(void) {
  if (!trusted_dir())
    return -1;
  int fd = channel();
  if (fd < 0)
    return -1;
  if (!connect(fd, (const struct sockaddr *)&endpoint, sizeof endpoint) &&
      peer(fd, 1, NULL))
    return fd;
  close(fd);
  return -1;
}

// Only the lock holder may reclaim the pathname left by a killed Manager.
// /run is root-owned, including on the standalone router test image.
static int reclaim(void) {
  struct stat st;
  if (lstat(endpoint.sun_path, &st))
    return errno == ENOENT;
  if (!S_ISSOCK(st.st_mode) || st.st_uid || st.st_nlink != 1)
    return 0;
  int probe = channel();
  if (probe < 0)
    return 0;
  int stale =
      connect(probe, (const struct sockaddr *)&endpoint, sizeof endpoint) < 0 &&
      errno == ECONNREFUSED;
  close(probe);
  struct stat now;
  return stale && !lstat(endpoint.sun_path, &now) && now.st_dev == st.st_dev &&
         now.st_ino == st.st_ino && !unlink(endpoint.sun_path);
}

void web_stop(void) {
  if (listener >= 0) {
    close(listener);
    listener = -1;
    struct stat st;
    if (bound && !lstat(endpoint.sun_path, &st) &&
        st.st_dev == published.st_dev && st.st_ino == published.st_ino)
      unlink(endpoint.sun_path);
    bound = 0;
    sigset_t pending;
    sigemptyset(&pending);
    sigaddset(&pending, SIGIO);
    struct timespec zero = {0};
    while (sigtimedwait(&pending, NULL, &zero) >= 0 || errno == EINTR) {
    }
    sigprocmask(SIG_SETMASK, &original, NULL);
  }
  if (owner >= 0) {
    close(owner);
    owner = -1;
  }
}

// The SDK wraps connected descriptors but has no Unix accept primitive.
// Deliver readiness to this thread's nonblocking signalfd. Drain accept4
// until EAGAIN before waiting, since Linux can coalesce notifications.
int web_listen(void) {
  if (listener >= 0 || !trusted_dir())
    return -1;
  owner = record(MANAGER_LOCK, 1);
  if (owner < 0 || !reclaim())
    goto failed;
  sigset_t signals;
  sigemptyset(&signals);
  sigaddset(&signals, SIGIO);
  if (sigprocmask(SIG_BLOCK, &signals, &original))
    goto failed;
  listener = channel();
  if (listener < 0) {
    sigprocmask(SIG_SETMASK, &original, NULL);
    goto failed;
  }
  struct f_owner_ex target = {.type = F_OWNER_TID, .pid = gettid()};
  mode_t mask = umask(077);
  int result =
      bind(listener, (const struct sockaddr *)&endpoint, sizeof endpoint);
  umask(mask);
  if (result || lstat(endpoint.sun_path, &published))
    goto failed;
  bound = 1;
  if (chown(endpoint.sun_path, 0, WORKER) || chmod(endpoint.sun_path, 0620) ||
      listen(listener, 64) || fcntl(listener, F_SETOWN_EX, &target) ||
      fcntl(listener, F_SETFL, O_NONBLOCK | O_ASYNC))
    goto failed;
  int fd = signalfd(-1, &signals, SFD_CLOEXEC | SFD_NONBLOCK);
  if (fd >= 0)
    return fd;
failed:
  web_stop();
  return -1;
}

int web_accept(void) {
  int fd = accept4(listener, NULL, NULL, SOCK_CLOEXEC | SOCK_NONBLOCK);
  if (fd < 0)
    return errno == EAGAIN ? -1 : errno == EINTR ? -2 : -3;
  if (peer(fd, 0, NULL))
    return fd;
  close(fd);
  return -2;
}
