#define _GNU_SOURCE
#include <moonbit.h>
#include <errno.h>
#include <fcntl.h>
#include <linux/watchdog.h>
#include <linux/magic.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/vfs.h>
#include <net/if.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/prctl.h>
#include <sys/reboot.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

int openlepus_loopback_up(void) {
  int fd = socket(AF_INET, SOCK_DGRAM | SOCK_CLOEXEC, 0);
  if (fd < 0) return errno;
  struct ifreq link = {.ifr_name = "lo"};
  int err = 0;
  if (ioctl(fd, SIOCGIFFLAGS, &link) < 0) {
    err = errno;
  } else if (!(link.ifr_flags & IFF_LOOPBACK)) {
    err = ENODEV;
  } else if (!(link.ifr_flags & IFF_UP)) {
    link.ifr_flags |= IFF_UP;
    if (ioctl(fd, SIOCSIFFLAGS, &link) < 0) err = errno;
  }
  close(fd);
  return err;
}

// Signals are blocked outside ppoll so that a child exiting between waitpid
// and ppoll will wake PID 1 even when the serial console stays idle.
static sigset_t original_mask;
static volatile sig_atomic_t power_signal;

static void on_signal(int sig) {
  if (sig != SIGCHLD) power_signal = sig;
}

// PID 1 runs this before any worker can create files under /run.
int openlepus_runtime_dirs(void) {
  struct statfs root;
  if (statfs("/", &root)) return errno;
  if (root.f_type != SQUASHFS_MAGIC) return 0;
  unsigned long flags = MS_NOSUID | MS_NODEV | MS_NOEXEC;
  if (mount("tmpfs", "/run", "tmpfs", flags, "mode=0755") ||
      mkdir("/run/wifi", 0700) ||
      mount("tmpfs", "/tmp", "tmpfs", flags, "mode=1777"))
    return errno;
  return 0;
}

int openlepus_console(int log_only) {
  int fd = open("/dev/console", O_RDWR | O_NOCTTY);
  if (fd < 0) return errno;
  // A production console must not echo input or translate control characters
  // into signals. Non-TTY consoles have no terminal line discipline to alter.
  if (log_only && isatty(fd)) {
    struct termios mode;
    if (tcgetattr(fd, &mode)) { int err = errno; close(fd); return err; }
    mode.c_lflag &= ~(ECHO | ECHOE | ECHOK | ECHONL | ISIG);
    if (tcsetattr(fd, TCSAFLUSH, &mode)) { int err = errno; close(fd); return err; }
  }
  for (int n = 0; n <= 2; n++) {
    if (dup2(fd, n) < 0) return errno;
  }
  if (fd > 2) close(fd);
  setvbuf(stdout, NULL, _IONBF, 0);
  struct sigaction action = {.sa_handler = on_signal, .sa_flags = SA_NOCLDSTOP};
  sigemptyset(&action.sa_mask);
  sigaddset(&action.sa_mask, SIGCHLD);
  sigaddset(&action.sa_mask, SIGTERM);
  sigaddset(&action.sa_mask, SIGINT);
  if (sigprocmask(SIG_BLOCK, &action.sa_mask, &original_mask) ||
      sigaction(SIGCHLD, &action, NULL) || sigaction(SIGINT, &action, NULL) ||
      sigaction(SIGTERM, &action, NULL)) return errno;
  return 0;
}

// Canonical mode returns at most one line. Never busy-loop on a closed tty.
int openlepus_input(unsigned char *buf, int timeout_ms, int serial, int inbox, int control) {
  static struct pollfd tty = {.fd = STDIN_FILENO, .events = POLLIN};
  struct pollfd channels[] = {
    {.fd = serial ? tty.fd : -1, .events = POLLIN},
    {.fd = inbox, .events = POLLIN},
    {.fd = control, .events = POLLIN},
  };
  struct timespec limit = {timeout_ms / 1000, (timeout_ms % 1000) * 1000000L};
  // The direct profiles have no serial commands. Wake for input but leave
  // each controller packet intact for the supervisor's nonblocking drain.
  int ready = ppoll(channels, sizeof channels / sizeof channels[0],
                    timeout_ms < 0 ? NULL : &limit, &original_mask);
  if (power_signal) {
    int sig = power_signal;
    power_signal = 0;
    return -sig;
  }
  if (ready <= 0 || !serial || !channels[0].revents) return 0;
  int n = read(tty.fd, buf, Moonbit_array_length(buf));
  if (n < 0 || (n == 0 && (channels[0].revents & POLLHUP))) tty.fd = -1;
  return n > 0 ? n : 0;
}

// The strings are borrowed for the duration of this call. After fork the
// child has its own copy and may only restore its mask, prepare fds and
// privileges, then exec or _exit. Never re-enter the MoonBit runtime.
int openlepus_spawn(const char *path, const char *role, int no_new_privs,
                    int sender) {
  pid_t pid = fork();
  if (pid < 0) return -errno;
  if (pid > 0) return pid;
  if (sigprocmask(SIG_SETMASK, &original_mask, NULL)) _exit(126);
  int fd = open("/dev/null", O_RDONLY);
  if (fd < 0 || dup2(fd, STDIN_FILENO) < 0) _exit(126);
  if (fd > 0) close(fd);
  // Pass just the controller endpoint. A same-number dup2 would leave
  // FD_CLOEXEC set, so handle that case explicitly.
  if (sender >= 0 &&
      (sender == 3 ? fcntl(sender, F_SETFD, 0) : dup2(sender, 3)) < 0)
    _exit(126);
  if (no_new_privs && prctl(PR_SET_NO_NEW_PRIVS, 1L, 0L, 0L, 0L)) _exit(126);
  execl(path, path, *role ? role : (char *)NULL, (char *)NULL);
  _exit(127);
}

int openlepus_reap(int *status) {
  pid_t pid;
  do {
    pid = waitpid(-1, status, WNOHANG);
  } while (pid < 0 && errno == EINTR);
  if (pid < 0) return errno == ECHILD ? 0 : -errno;
  return pid;
}

int openlepus_open_readonly(const char *path) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  return fd < 0 ? -errno : fd;
}

int openlepus_power(int restart) {
  return reboot(restart ? RB_AUTOBOOT : RB_POWER_OFF);
}

int openlepus_watchdog_ping(int fd) {
  int unused = 0;
  return ioctl(fd, WDIOC_KEEPALIVE, &unused) < 0 ? errno : 0;
}

static int configure_watchdog(int fd, int seconds) {
  struct watchdog_info info = {0};
  if (ioctl(fd, WDIOC_GETSUPPORT, &info) < 0) return errno;
  if (memcmp(info.identity, "mtk-wdt", sizeof("mtk-wdt"))) return ENODEV;
  // With a bark IRQ the MediaTek driver starts in dual-stage mode.
  int pre = 0, actual = seconds;
  if ((info.options & WDIOF_PRETIMEOUT) &&
      ioctl(fd, WDIOC_SETPRETIMEOUT, &pre) < 0) return errno;
  if (ioctl(fd, WDIOC_SETTIMEOUT, &actual) < 0 ||
      ioctl(fd, WDIOC_GETTIMEOUT, &actual) < 0 ||
      ioctl(fd, WDIOC_GETPRETIMEOUT, &pre) < 0) return errno;
  if (actual != seconds || pre != 0) return ERANGE;
  return openlepus_watchdog_ping(fd);
}

int openlepus_watchdog_open(int seconds, int *owner) {
  *owner = -1;
  int fd = open("/dev/watchdog0", O_WRONLY | O_CLOEXEC);
  if (fd < 0) return errno;
  int err = configure_watchdog(fd, seconds);
  if (err) {
    // Opening starts the timer. An ordinary close can leave it running.
    int disable = WDIOS_DISABLECARD;
    if (ioctl(fd, WDIOC_SETOPTIONS, &disable) == 0) {
      close(fd);
      return err;
    }
    // Never abandon a possibly live timer when disarming failed.
  }
  *owner = fd;
  return err;
}

// Only explicitly selected public device context crosses the login reset.
int openlepus_console_context(const unsigned char *body, size_t used) {
  const char *tmp = "/run/lepus-console-context.tmp";
  unlink(tmp);
  int fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0400);
  if (fd < 0) return errno;
  size_t pos = 0;
  int err = 0;
  while (pos < used) {
    ssize_t n = write(fd, body + pos, used - pos);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) { err = errno ? errno : EIO; break; }
    pos += n;
  }
  if (close(fd) && !err) err = errno;
  if (!err && rename(tmp, "/run/lepus-console-context")) err = errno;
  if (err) unlink(tmp);
  return err;
}
