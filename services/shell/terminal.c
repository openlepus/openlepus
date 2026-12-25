#include <errno.h>
#include <moonbit.h>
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
int openlepus_console_names(unsigned char *names) {
  if (geteuid() != 0 || getppid() != 1) return -1;
  int fd = open("/sys/class/tty/console/active", O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -1;
  ssize_t n = read(fd, names, Moonbit_array_length(names));
  close(fd);
  return n;
}

// Only PID 1 may start the maintenance console. Open a fresh controlling TTY
// for this process; the console is optional and failures do not stop PID 1.
int openlepus_shell_console(int kind) {
  if (geteuid() != 0 || getppid() != 1) return EPERM;
  const char *device = kind == 1 ? "/dev/ttyS0" : kind == 2 ? "/dev/ttyAMA0" : NULL;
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
