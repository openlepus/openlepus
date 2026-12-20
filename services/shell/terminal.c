#include <errno.h>
#include <fcntl.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <termios.h>
#include <unistd.h>

static struct termios saved;
static int active;

// Select only a supported kernel console. The last active console is the
// one used by /dev/console; never interpret a kernel string as a pathname.
static const char *console_device(void) {
  int fd = open("/sys/class/tty/console/active", O_RDONLY | O_CLOEXEC);
  if (fd < 0) return NULL;
  char names[128];
  ssize_t n = read(fd, names, sizeof(names) - 1);
  close(fd);
  if (n <= 0 || n == (ssize_t)sizeof(names) - 1) return NULL;
  names[n] = '\0';
  while (n > 0 && (names[n - 1] == '\n' || names[n - 1] == ' ')) names[--n] = '\0';
  char *last = strrchr(names, ' ');
  last = last ? last + 1 : names;
  if (strcmp(last, "ttyS0") == 0) return "/dev/ttyS0";
  if (strcmp(last, "ttyAMA0") == 0) return "/dev/ttyAMA0";
  return NULL;
}

// Only PID 1 may start the maintenance console. Open a fresh controlling TTY
// for this process; the console is optional and failures do not stop PID 1.
int openlepus_shell_console(void) {
  if (geteuid() != 0 || getppid() != 1) return EPERM;
  const char *device = console_device();
  if (!device) return ENOTTY;
  if (setsid() < 0) return errno;
  int fd = open(device, O_RDWR | O_NOCTTY | O_CLOEXEC | O_NOFOLLOW);
  if (fd < 0) return errno;
  struct stat st;
  if (fstat(fd, &st)) {
    int err = errno;
    close(fd);
    return err;
  }
  if (!S_ISCHR(st.st_mode)) { close(fd); return ENOTTY; }
  if (ioctl(fd, TIOCSCTTY, 0)) {
    int err = errno;
    close(fd);
    return err;
  }
  for (int n = 0; n <= 2; n++) {
    if (dup2(fd, n) < 0) {
      int err = errno;
      close(fd);
      return err;
    }
  }
  if (fd > 2) close(fd);
  return 0;
}

// A missing, replaced, oversized or non-private record never authenticates.
// The fixed path is installed only in the opt-in maintenance image.
int openlepus_shell_credential(unsigned char *out) {
  int fd = open("/etc/lepus-serial-credential", O_RDONLY | O_NOFOLLOW | O_CLOEXEC);
  if (fd < 0) return -errno;
  struct stat st;
  if (fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_uid != 0 ||
      (st.st_mode & 07777) != 0600 || st.st_size != 61) {
    close(fd);
    return -EPERM;
  }
  size_t used = 0;
  while (used < 61) {
    ssize_t n = read(fd, out + used, 61 - used);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) { close(fd); return -EIO; }
    used += n;
  }
  close(fd);
  return out[60] == '\n' ? 60 : -EINVAL;
}

// One terminal session per process. No descriptors or privileges are acquired.
int openlepus_shell_enter(void) {
  if (active) return EBUSY;
  if (!isatty(0) || !isatty(1)) return ENOTTY;
  if (tcgetattr(0, &saved)) return errno;
  struct termios mode = saved;
  mode.c_lflag &= ~(ICANON | ECHO | ISIG | IEXTEN);
  mode.c_iflag &= ~(IXON | IXOFF);
  mode.c_cc[VMIN] = 1;
  mode.c_cc[VTIME] = 0;
  if (tcsetattr(0, TCSANOW, &mode)) return errno;
  active = 1;
  return 0;
}

void openlepus_shell_leave(void) {
  if (active) {
    tcsetattr(0, TCSANOW, &saved);
    active = 0;
  }
}

int openlepus_shell_flush_input(void) {
  return tcflush(0, TCIFLUSH) ? errno : 0;
}
