// Only for a disposable ARM64 Linux router. Run before the real /init.
// The observer never opens a request or changes controller state.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static long now(void) {
  struct timespec t;
  clock_gettime(CLOCK_BOOTTIME, &t);
  return t.tv_sec * 1000000L + t.tv_nsec / 1000;
}

static void die(const char *reason) {
  dprintf(1, "X3 error %s\n", reason);
  _exit(2);
}

static int load(const char *path, char *buf, size_t cap) {
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) return -1;
  int n = read(fd, buf, cap - 1);
  close(fd);
  if (n >= 0) buf[n] = 0;
  return n;
}

static long field(const char *s, const char *key) {
  const char *p = strstr(s, key);
  return p ? strtol(p + strlen(key), NULL, 10) : -1;
}

static int proc(int pid, const char *key, char *buf, size_t size) {
  char path[96];
  snprintf(path, sizeof path, "/proc/%d/%s", pid, key);
  return load(path, buf, size);
}

// Synthetic LAN only. Verify a fresh TXT reply, independently of process state.
static long txt(void) {
  static const unsigned char question[] = "\x05ready\x09openlepus\x04test\0\0\x10\0\1";
  static const unsigned char answer[] = "\xc0\x0c\0\x10\0\1\0\0\0\0\0\6\5wired";
  unsigned char q[12 + sizeof question - 1] = {0}, r[512];
  uint16_t id = htons((uint16_t)now());
  memcpy(q, &id, 2);
  q[5] = 1;
  memcpy(q + 12, question, sizeof question - 1);
  struct sockaddr_in addr = {
      .sin_family = AF_INET, .sin_port = htons(53), .sin_addr.s_addr = inet_addr("10.42.0.1")};
  int fd = socket(AF_INET, SOCK_DGRAM, 0);
  if (fd < 0 || connect(fd, (struct sockaddr *)&addr, sizeof addr)) die("local socket");
  struct pollfd p = {.fd = fd, .events = POLLIN};
  if (send(fd, q, sizeof q, 0) != sizeof q || poll(&p, 1, 500) != 1) die("TXT timeout");
  int n = recv(fd, r, sizeof r, MSG_DONTWAIT);
  long t = now();
  close(fd);
  if (n != (int)(sizeof q + sizeof answer - 1)) die("TXT size");
  q[2] = 0x84;
  q[7] = 1;
  r[3] &= 0x7f; // Local records do not require recursion.
  if (r[3] || memcmp(q, r, sizeof q) || memcmp(answer, r + sizeof q, sizeof answer - 1))
    die("TXT mismatch");
  return t;
}

// Combined dnsmasq owns the DNS pidfile alone. A malformed file is never absent.
static int pidfile(const char *path) {
  char buf[32], *end;
  int n = load(path, buf, sizeof buf);
  if (n < 0 && errno == ENOENT) return 0;
  if (n < 1 || n > 10 || buf[0] < '1' || buf[0] > '9') die("pidfile");
  long pid = strtol(buf, &end, 10);
  if (pid <= 1 || pid > INT32_MAX || end + (*end == '\n') != buf + n) die("pidfile content");
  return (int)pid;
}

// These are the standalone device commands, including argv[0] and the last NUL.
static int native_dhcp(const char *buf, int len) {
  static const char prefix[] = "/usr/sbin/lepus-dhcp\0--pid-file=/run/dhcp.pid\0eth0\0"
                               "10.42.0.1\0" "255.255.255.0\0" "10.42.0.100";
  if (len != (int)(sizeof prefix + sizeof "10.42.0.150") || memcmp(buf, prefix, sizeof prefix))
    die("DHCP command");
  if (!memcmp(buf + sizeof prefix, "10.42.0.150", sizeof "10.42.0.150")) return 150;
  if (!memcmp(buf + sizeof prefix, "10.42.0.160", sizeof "10.42.0.160")) return 160;
  die("DHCP pool");
  return 0;
}

// The census omits raw arguments. Linux procfs memory units are KiB.
static void snapshot(int seq) {
  char buf[8192], path[128], exe[192];
  if (load("/proc/meminfo", buf, sizeof buf) < 0) die("meminfo");
  dprintf(1, "X3 mem %d %ld %ld %ld %ld\n", seq, now(), field(buf, "MemTotal:"),
          field(buf, "MemAvailable:"), field(buf, "Cached:"));
  int dhcp = pidfile("/run/dhcp.pid"), dns = pidfile("/run/dns.pid");
  dprintf(1, "X3 workers %d %d %d\n", seq, dhcp, dns);
  DIR *d = opendir("/proc");
  if (!d) die("proc");
  struct dirent *e;
  while ((e = readdir(d))) {
    int pid = atoi(e->d_name);
    if (pid <= 0) continue;
    snprintf(path, sizeof path, "/proc/%d/exe", pid);
    int n = readlink(path, exe, sizeof exe - 1);
    if (n < 1) continue;
    exe[n] = 0;
    if (proc(pid, "status", buf, sizeof buf) < 0) continue;
    long rss = field(buf, "VmRSS:"), hwm = field(buf, "VmHWM:");
    long vcs = field(buf, "voluntary_ctxt_switches:");
    long threads = field(buf, "Threads:");
    long pss = proc(pid, "smaps_rollup", buf, sizeof buf) >= 0 ? field(buf, "\nPss:") : -1;
    if (proc(pid, "stat", buf, sizeof buf) < 0) continue;
    char *end = strrchr(buf, ')'), *save = NULL;
    long ticks = 0, birth = -1, parent = -1;
    if (!end) die("stat");
    for (int i = 3; i <= 22; i++) {
      char *v = strtok_r(i == 3 ? end + 1 : NULL, " ", &save);
      if (!v) die("stat length");
      if (i == 4) parent = atol(v);
      if (i == 14 || i == 15) ticks += atol(v);
      if (i == 22) birth = atol(v);
    }
    // A transient helper can still show its parent's name before exec.
    if ((!strcmp(exe, "/network") || !strcmp(exe, "/router")) && parent != 1) continue;
    int flags = 0, last = 0;
    int len = proc(pid, "cmdline", buf, sizeof buf);
    if (!strcmp(exe, "/usr/sbin/dnsmasq")) {
      for (int i = 0; i < len; i += strlen(buf + i) + 1) {
        if (sscanf(buf + i, "--dhcp-range=10.42.0.100,10.42.0.%d,", &last) == 1) flags |= 1;
        if (!strcmp(buf + i, "--txt-record=ready.openlepus.test,wired")) flags |= 2;
        if (!strcmp(buf + i, "--port=0")) flags |= 4;
      }
    } else if (!strcmp(exe, "/usr/sbin/lepus-dhcp")) {
      flags = 1;
      last = native_dhcp(buf, len);
    } else if (!strcmp(exe, "/usr/sbin/lepus-dns")) {
      static const char command[] = "/usr/sbin/lepus-dns\0--pid-file=/run/dns.pid\0eth0\0"
                                    "10.42.0.1\0board\0" "192.0.2.1\0eth1";
      if (len != (int)sizeof command || memcmp(buf, command, sizeof command)) die("DNS command");
      flags = 2;
    }
    dprintf(1, "X3 proc %d %d %ld %s %ld %ld %ld %ld %ld %ld %d %d %d %ld\n", seq, pid, birth,
            exe, rss, hwm, pss, ticks, vcs, threads, flags, last, len, parent);
  }
  closedir(d);
  if (dhcp != pidfile("/run/dhcp.pid") || dns != pidfile("/run/dns.pid")) die("worker changed");
  const char *files[] = {"/rules", "/run/admin-listen.conf", "/run/wan.servers", "/run/leases",
                         "/state/settings"};
  for (unsigned i = 0; i < sizeof files / sizeof *files; i++) {
    struct stat st;
    dprintf(1, "X3 file %d %s %ld\n", seq, files[i], stat(files[i], &st) ? -1L : (long)st.st_size);
  }
}

static void system_stats(int seq) {
  char buf[16384];
  if (load("/proc/stat", buf, sizeof buf) < 0) die("cpu stats");
  long user, nice, sys, idle, io, irq, soft, steal;
  if (sscanf(buf, "cpu %ld %ld %ld %ld %ld %ld %ld %ld", &user, &nice, &sys, &idle, &io, &irq,
             &soft, &steal) != 8)
    die("cpu fields");
  dprintf(1, "X3 sys %d %ld %ld %ld %ld %ld %ld\n", seq, now(),
          user + nice + sys + irq + soft + steal, idle, io, field(buf, "\nprocesses "),
          sysconf(_SC_CLK_TCK));
}

static void consume(int fd) {
  union {
    struct inotify_event align;
    char buf[16384];
  } events;
  int seq = 1, batch = 0;
  for (;;) {
    int n = read(fd, events.buf, sizeof events.buf);
    if (n <= 0) die("inotify read");
    long at = now();
    batch++;
    for (int i = 0; i < n;) {
      struct inotify_event *e = (void *)(events.buf + i);
      i += sizeof *e + e->len;
      if (e->mask & IN_Q_OVERFLOW) die("inotify overflow");
      if (!e->len) continue;
      if (!strcmp(e->name, "trial") || !strcmp(e->name, "confirm")) {
        dprintf(1, "X3 %s %s %ld %d\n", e->name, e->mask & IN_OPEN ? "open" : "submit", at, batch);
      } else if (!strcmp(e->name, "active") && (e->mask & IN_MOVED_TO)) {
        char active[4096], saved[2048];
        if (load("/run/active", active, sizeof active) <= 0) die("no active state");
        if (strstr(active, "\"deadline\":0") &&
            (load("/state/settings", saved, sizeof saved) <= 0 || !strstr(active, saved)))
          die("saved settings mismatch");
        long read_at = now(), verified = txt();
        seq++;
        system_stats(seq);
        snapshot(seq);
        // The host accepts only the isolated static wired fixture. This
        // local serial value is consumed in memory and never persisted.
        dprintf(1, "X3 active %d %ld %ld %ld %s\n", seq, at, read_at, verified, active);
      }
    }
  }
}

int main(void) {
  const char *mode = getenv("X3_WINDOW");
  if (getpid() != 1 || !mode || atoi(mode) < 1 || atoi(mode) > 300) return 2;
  int idle_seconds = atoi(mode);
  int pid = fork();
  if (pid < 0) die("fork");
  if (pid) {
    execl("/init", "/init", (char *)NULL);
    die("init");
  }
  long end = now() + 20000000;
  // Permit comparison with older images that published directly under /run.
  while (access("/run/observations/wired-health", R_OK) && access("/run/wired-health", R_OK)) {
    if (now() > end) die("wired timeout");
    usleep(50000);
  }
  sleep(4);
  txt();
  snapshot(0);
  system_stats(0);
  sleep(idle_seconds);
  system_stats(1);
  snapshot(1);
  int fd = inotify_init1(IN_CLOEXEC);
  if (fd < 0 || inotify_add_watch(fd, "/run", IN_OPEN | IN_MOVED_TO) < 0) die("inotify");
  dprintf(1, "X3 go %ld\n", now());
  consume(fd);
}
