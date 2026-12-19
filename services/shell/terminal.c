#include <errno.h>
#include <termios.h>
#include <unistd.h>

static struct termios saved;
static int active;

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

// Transitional getty handoff. Disable echo before login emits any prompt;
// BusyBox login still owns authentication and execs the configured shell.
int openlepus_login_handoff(void) {
  struct termios mode;
  if (geteuid() != 0 || !isatty(0) || !isatty(1)) return EPERM;
  if (tcgetattr(0, &mode)) return errno;
  mode.c_lflag &= ~(ECHO | ECHOE | ECHOK | ECHONL);
  if (tcsetattr(0, TCSANOW, &mode)) return errno;
  execl("/bin/busybox", "/bin/busybox", "login", (char *)NULL);
  return errno;
}
