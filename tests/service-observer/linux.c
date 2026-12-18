// Disposable direct-boot guests only. No service or benchmark code links this.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <termios.h>
#include <unistd.h>

int mc_terminal(void) {
  struct termios tty;
  if (tcgetattr(0, &tty)) return -1;
  tty.c_lflag = (tty.c_lflag & ~ECHO) | ICANON;
  return tcsetattr(0, TCSANOW, &tty);
}

int mc_read(char *buf, int size) {
  int n;
  do n = read(0, buf, size); while (n < 0 && errno == EINTR);
  return n;
}

int mc_access(const char *path, int mode) {
  return access(path, mode) ? errno : 0;
}

int mc_wan_addresses(void) {
  struct ifaddrs *all;
  if (getifaddrs(&all)) return -1;
  for (struct ifaddrs *it = all; it; it = it->ifa_next) {
    if (!it->ifa_addr || it->ifa_addr->sa_family != AF_INET || strcmp(it->ifa_name, "eth1")) continue;
    const struct sockaddr_in *ip = (void *)it->ifa_addr, *mask = (void *)it->ifa_netmask;
    if (!mask) { freeifaddrs(all); return -1; }
    dprintf(1, "owner: wan inet %s/%d\n", inet_ntoa(ip->sin_addr), __builtin_popcount(mask->sin_addr.s_addr));
  }
  freeifaddrs(all);
  return 0;
}

int mc_pidfd(int pid) { return syscall(SYS_pidfd_open, pid, 0); }
int mc_signal(int fd, int sig) { return syscall(SYS_pidfd_send_signal, fd, sig, NULL, 0); }

struct contender {
  int gate[2];
  const char *path;
};

static int contender(void *arg) {
  struct contender *c = arg;
  close(c->gate[1]);
  char go;
  if (read(c->gate[0], &go, 1) != 1 || getppid() != 1 ||
      prctl(PR_SET_NO_NEW_PRIVS, 1L, 0L, 0L, 0L)) return 126;
  int fd = open("/dev/null", O_RDONLY | O_CLOEXEC);
  if (fd < 0 || dup2(fd, 0) < 0) return 126;
  execl(c->path, c->path, "network", (char *)NULL);
  return 127;
}

// Announce the pid before exec. PID 1 must observe the actual wait status.
int mc_duplicate_owner(const char *path) {
  struct contender c = {.path = path};
  if (pipe2(c.gate, O_CLOEXEC)) return -1;
  _Alignas(16) char stack[16384];
  int pid = clone(contender, stack + sizeof stack, CLONE_PARENT | SIGCHLD, &c);
  close(c.gate[0]);
  int rc = -1;
  if (pid > 1) {
    dprintf(1, "MC1 duplicate pid=%d\n", pid);
    if (write(c.gate[1], "x", 1) == 1) rc = 0;
  }
  close(c.gate[1]);
  return rc;
}

int mc_action(const char *line) {
  const char *file = "/run/sm-action", *tmp = "/run/sm-action.tmp";
  if (access(file, F_OK) == 0 || errno != ENOENT) return -1;
  int fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
  if (fd < 0) return -1;
  int count = dprintf(fd, "%s\n", line);
  if (!close(fd) && count == (int)strlen(line) + 1 && !rename(tmp, file)) return 0;
  unlink(tmp);
  return -1;
}
