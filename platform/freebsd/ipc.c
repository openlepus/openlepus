#include <sys/types.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <sys/event.h>
#include <sys/un.h>
#include <sys/ucred.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <signal.h>
#include <string.h>
#include <pthread.h>
#include <time.h>
#include <grp.h>
#define WORKER 65534
static int role, listener = -1, owner = -1, kq = -1, wake[2];
static const char *names[] = {"invalid", "httpd", "manager", "controller"};
static const char *locks[] = {"", "/run/http.lock", "/run/manager.lock",
                              "/run/controller.lock"};
static const struct sockaddr_un endpoints[] = {
    {},
    {},
    {.sun_family = AF_UNIX, .sun_path = "/run/lepus-web.sock"},
    {.sun_family = AF_UNIX, .sun_path = "/run/lepus-network.sock"}};
int lan_read(void);
static long uptime(void) {
  struct timespec t;
  clock_gettime(CLOCK_UPTIME, &t);
  return t.tv_sec;
}
extern uint32_t lan_addresses[3];
int role_id(uint32_t first, uint32_t second, uint32_t third) {
  lan_addresses[0] = first;
  lan_addresses[1] = second;
  lan_addresses[2] = third;
  const char *r = getenv("ROLE");
  role = r ? atoi(r) : 0;
  if (role < 1 || role > 3)
    exit(2);
  signal(SIGPIPE, SIG_IGN);
  fprintf(stderr, "START %s pid=%d uid=%d t=%ld\n", names[role], getpid(),
          getuid(), uptime());
  return role;
}
void report_stage(int i) {
  fprintf(stderr, "STAGE %d t=%ld n=%d pid=%d\n", i, uptime(), lan_read(),
          getpid());
}
int drop_priv(void) {
  if (setgroups(0, NULL) || setgid(WORKER) || setuid(WORKER) ||
      getuid() != WORKER || getgid() != WORKER)
    return -1;
  fprintf(stderr, "DROP pid=%d uid=%d gid=%d\n", getpid(), getuid(), getgid());
  return 0;
}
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
int web_register(const char *addr) {
  if (!trusted_dir() || role != 1 || strcmp(addr, "vtnet0"))
    return -1;
  return record(locks[1], 1);
}
void web_unregister(int fd) { close(fd); }
static int peer(int fd, int want) {
  struct xucred u = {0};
  socklen_t size = sizeof u;
  int ret = getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &u, &size);
  int file = record(locks[want], 0);
  struct flock l = {.l_type = F_RDLCK, .l_whence = SEEK_SET};
  int locked = file >= 0 && !fcntl(file, F_GETLK, &l) && l.l_type == F_WRLCK;
  if (file >= 0)
    close(file);
  uid_t uid = want == 1 ? WORKER : 0;
  int ok = !ret && size == sizeof u && u.cr_version == XUCRED_VERSION &&
           u.cr_uid == uid && u.cr_ngroups > 0 && u.cr_gid == uid &&
           u.cr_pid > 1 && locked && l.l_pid == u.cr_pid;
  static int last[4];
  if (!ok || last[want] != u.cr_pid)
    fprintf(
        stderr,
        "PEER %s <- %s %s pid=%d uid=%d gid=%d lock=%d ret=%d size=%d t=%ld\n",
        names[role], names[want], ok ? "OK" : "DENY", u.cr_pid, u.cr_uid,
        u.cr_gid, l.l_pid, ret, size, uptime());
  if (ok)
    last[want] = u.cr_pid;
  return ok;
}
int web_current(int fd, const char *addr) {
  char ip[32];
  int n = lan_read();
  if (n < 1 || n > 3) return 0;
  struct in_addr address = {.s_addr = htonl(lan_addresses[n - 1])};
  return inet_ntop(AF_INET, &address, ip, sizeof ip) && !strcmp(ip, addr) && peer(fd, 1);
}
int web_connect(void) {
  if (!trusted_dir() || role < 1 || role > 2)
    return -1;
  int fd = channel();
  if (fd < 0)
    return -1;
  const struct sockaddr_un *p = &endpoints[role + 1];
  if (!connect(fd, (const struct sockaddr *)p, sizeof *p) && peer(fd, role + 1))
    return fd;
  close(fd);
  return -1;
}
static void *notify(void *unused) {
  (void)unused;
  struct kevent e;
  char signal[128] = {0};
  for (;;) {
    int n = kevent(kq, NULL, 0, &e, 1, NULL);
    if (n < 0 && errno == EINTR)
      continue;
    if (n != 1)
      break;
    if (write(wake[1], signal, 128) < 0 && errno != EAGAIN)
      break;
  }
  return NULL;
}
int web_listen(void) {
  if (!trusted_dir() || role < 2 || role > 3)
    return -1;
  owner = record(locks[role], 1);
  if (owner < 0) {
    perror("role lock");
    return -1;
  }
  const struct sockaddr_un *p = &endpoints[role];
  struct stat st;
  if (!lstat(p->sun_path, &st)) {
    if (!S_ISSOCK(st.st_mode) || st.st_uid || st.st_nlink != 1)
      return -1;
    int test = channel();
    if (test < 0)
      return -1;
    if (connect(test, (const struct sockaddr *)p, sizeof *p) >= 0 ||
        errno != ECONNREFUSED)
      return -1;
    close(test);
    if (unlink(p->sun_path))
      return -1;
    fprintf(stderr, "RECLAIM %s\n", p->sun_path);
  } else if (errno != ENOENT)
    return -1;
  listener = channel();
  umask(077);
  if (listener < 0 || bind(listener, (const struct sockaddr *)p, sizeof *p) ||
      chown(p->sun_path, 0, role == 2 ? WORKER : 0) ||
      chmod(p->sun_path, role == 2 ? 0620 : 0600) || listen(listener, 64)) {
    perror("listen");
    return -1;
  }
  // Preserve one complete 128-byte wakeup per read in the shared channel.
  if (socketpair(AF_UNIX, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0, wake))
    return -1;
  kq = kqueue();
  fcntl(kq, F_SETFD, FD_CLOEXEC);
  struct kevent e;
  EV_SET(&e, listener, EVFILT_READ, EV_ADD | EV_CLEAR, 0, 0, NULL);
  if (kevent(kq, &e, 1, NULL, 0, NULL) < 0)
    return -1;
  pthread_t id;
  if (pthread_create(&id, NULL, notify, NULL))
    return -1;
  pthread_detach(id);
  fprintf(stderr, "READY %s socket=%s kqueue=%d pid=%d t=%ld\n", names[role],
          p->sun_path, kq, getpid(), uptime());
  return wake[0];
}
void web_stop(void) {
  if (listener >= 0)
    close(listener);
  if (owner >= 0)
    close(owner);
}
int web_accept(void) {
  int fd = accept4(listener, NULL, NULL, SOCK_CLOEXEC | SOCK_NONBLOCK);
  if (fd < 0)
    return errno == EAGAIN ? -1 : errno == EINTR ? -2 : -3;
  if (peer(fd, role - 1))
    return fd;
  close(fd);
  return -2;
}
