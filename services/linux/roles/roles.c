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

// The control endpoint binds send/recv to byte buffers. Use distinct C
// symbols for the intent socket's borrowed native words so generated C
// never calls through a conflicting declaration of the same libc function.
int64_t lepus_intent_send(int fd, int64_t *words, uint64_t size, int flags) {
  return send(fd, words, size, flags);
}

int64_t lepus_intent_receive(int fd, int64_t *words, uint64_t size, int flags) {
  return recv(fd, words, size, flags);
}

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

int lepus_role_command(const char *path, char *buf, int size) {
  int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW);
  if (fd < 0)
    return -1;
  struct stat info;
  int n = fstat(fd, &info) == 0 && S_ISREG(info.st_mode)
              ? read_bounded(fd, buf, size)
              : -1;
  close(fd);
  return n;
}

// Keep both inode observations together. MoonBit checks the borrowed path
// and metadata only after both observations succeeded.
int lepus_role_image(int pid, const char *expected, char *image, unsigned *info) {
  char path[64];
  snprintf(path, sizeof path, "/proc/%d/exe", pid);
  ssize_t n = readlink(path, image, 128);
  struct stat file, running;
  if (n < 1 || n >= 128 || lstat(expected, &file) || !S_ISREG(file.st_mode) ||
      stat(path, &running) || file.st_dev != running.st_dev ||
      file.st_ino != running.st_ino)
    return -1;
  info[0] = file.st_uid;
  info[1] = file.st_mode;
  return n;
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

int lepus_follow_parent(int parent) {
  return !prctl(PR_SET_PDEATHSIG, SIGKILL) && getppid() == parent;
}

int lepus_restrict_worker(int uid, int gid, int parent) {
  if (uid <= 0 || gid <= 0 || parent < 1 || !lepus_restricted_root())
    return 0;
  if (setgroups(0, NULL) || setresgid(gid, gid, gid) ||
      setresuid(uid, uid, uid))
    return 0;
  // Credential changes clear the death signal. Arm it last and close the
  // race with a controller exit during dispatch or the privilege drop.
  return lepus_follow_parent(parent) && !getgroups(0, NULL) &&
         getuid() == (uid_t)uid && geteuid() == (uid_t)uid &&
         getgid() == (gid_t)gid && getegid() == (gid_t)gid &&
         prctl(PR_GET_NO_NEW_PRIVS, 0L, 0L, 0L, 0L) == 1;
}

// PID 1 duplicates the publisher onto fd 3. Seal it against subsequent exec
// before opening the controller's first resource or starting any children.
int lepus_claim_sender(void) {
  struct ucred peer;
  socklen_t len = sizeof peer;
  if (getsockopt(3, SOL_SOCKET, SO_PEERCRED, &peer, &len) ||
      len != sizeof peer || peer.pid != 1 || peer.uid || peer.gid ||
      fcntl(3, F_SETFD, FD_CLOEXEC) < 0)
    return -1;
  return 3;
}
