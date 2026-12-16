#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/file.h>
#include <sys/prctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

// All buffers are borrowed for the duration of the call. The caller rejects
// a full buffer, including a valid prefix followed by more input.
static int read_bounded(int fd, char *buf, int size) {
  int n = 0;
  while (n < size) {
    ssize_t k = read(fd, buf + n, size - n);
    if (k < 0 && errno == EINTR)
      continue;
    if (k < 0)
      return -1;
    if (!k)
      break;
    n += k;
  }
  return n;
}

int lepus_role_layout(char *buf, int size) {
  int fd =
      open("/etc/lepus-layout", O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
  if (fd < 0)
    return -1;
  struct stat info;
  int n = -1;
  if (!fstat(fd, &info) && S_ISREG(info.st_mode) && !info.st_uid &&
      !(info.st_mode & 0222) && info.st_nlink == 1)
    n = read_bounded(fd, buf, size);
  close(fd);
  return n;
}

int lepus_role_command(int pid, char *buf, int size) {
  char path[64];
  snprintf(path, sizeof path, "/proc/%d/cmdline", pid);
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0)
    return -1;
  int n = read_bounded(fd, buf, size);
  close(fd);
  return n;
}

int lepus_role_image(int pid, const char *expected) {
  char path[64], image[128];
  snprintf(path, sizeof path, "/proc/%d/exe", pid);
  ssize_t n = readlink(path, image, sizeof image);
  if (n < 1 || (size_t)n >= sizeof image || (size_t)n != strlen(expected) ||
      memcmp(image, expected, n))
    return 0;
  struct stat file, running;
  return !lstat(expected, &file) && S_ISREG(file.st_mode) && !file.st_uid &&
         !(file.st_mode & 0022) && !stat(path, &running) &&
         file.st_dev == running.st_dev && file.st_ino == running.st_ino;
}

// Keep the inode in place across restarts. Removing a lock file while an
// owner holds the descriptor could let a second owner lock a new inode.
int lepus_role_lock(const char *path) {
  int fd =
      open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0600);
  if (fd < 0)
    return -1;
  struct stat info;
  if (fstat(fd, &info) || !S_ISREG(info.st_mode) || info.st_nlink != 1 ||
      info.st_uid != geteuid() || (info.st_mode & 0077) ||
      flock(fd, LOCK_EX | LOCK_NB)) {
    close(fd);
    return -1;
  }
  return fd;
}

int lepus_restricted_root(void) {
  return !getuid() && !geteuid() && !getgid() && !getegid() &&
         prctl(PR_GET_NO_NEW_PRIVS, 0L, 0L, 0L, 0L) == 1;
}

static int follow_parent(int parent) {
  return !prctl(PR_SET_PDEATHSIG, SIGKILL) && getppid() == parent;
}

int lepus_follow_controller(int parent) {
  return parent > 1 && lepus_restricted_root() && follow_parent(parent);
}

int lepus_restrict_fixture(int uid, int gid, int parent) {
  if (uid <= 0 || gid <= 0 || parent < 1 || !lepus_restricted_root())
    return 0;
  if (setgroups(0, NULL) || setresgid(gid, gid, gid) ||
      setresuid(uid, uid, uid))
    return 0;
  // Credential changes clear the death signal. Arm it last and close the
  // race with a controller exit during dispatch or the privilege drop.
  return follow_parent(parent) && !getgroups(0, NULL) &&
         getuid() == (uid_t)uid && geteuid() == (uid_t)uid &&
         getgid() == (gid_t)gid && getegid() == (gid_t)gid &&
         prctl(PR_GET_NO_NEW_PRIVS, 0L, 0L, 0L, 0L) == 1;
}

// A fresh, one-way channel per controller. Only the child gets the write
// endpoint across exec. No pathname can publish to a replacement session.
int lepus_intent_pair(int *fds) {
  if (socketpair(AF_UNIX, SOCK_SEQPACKET | SOCK_CLOEXEC | SOCK_NONBLOCK, 0,
                 fds))
    return 0;
  if (!shutdown(fds[0], SHUT_WR) && !shutdown(fds[1], SHUT_RD))
    return 1;
  close(fds[0]);
  close(fds[1]);
  return 0;
}

// PID 1 duplicates the publisher onto fd 3. Seal it against subsequent exec
// before opening the controller's first resource or starting any children.
static int publisher = -1;
int lepus_claim_sender(void) {
  struct ucred peer;
  socklen_t len = sizeof peer;
  if (getppid() != 1 || getsockopt(3, SOL_SOCKET, SO_PEERCRED, &peer, &len) ||
      len != sizeof peer || peer.pid != 1 || peer.uid || peer.gid ||
      fcntl(3, F_SETFD, FD_CLOEXEC) < 0)
    return 0;
  publisher = 3;
  return 1;
}

int lepus_publisher(void) { return publisher; }

// Exactly one fixed-size packet per call. Never wait on a full queue or an
// idle controller. EOF, a bad frame and an empty live queue are distinct.
int lepus_send_intent(int fd, const int64_t *frame) {
  size_t len = 3 * sizeof *frame;
  return send(fd, frame, len, MSG_DONTWAIT | MSG_NOSIGNAL) == (ssize_t)len;
}

int lepus_receive_intent(int fd, int64_t *frame) {
  size_t len = 3 * sizeof *frame;
  ssize_t n = recv(fd, frame, len, MSG_DONTWAIT | MSG_TRUNC);
  if (n < 0 && (errno == EAGAIN || errno == EINTR))
    return 0;
  return n == (ssize_t)len ? 1 : -1;
}
