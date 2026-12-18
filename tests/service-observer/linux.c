// Disposable direct-boot guests only. Keep the real /init as PID 1.
// Never read inboxes, credentials or another process's environment.
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <termios.h>
#include <unistd.h>
#include "proc.h"

enum role { INIT, NETWORK, MANAGER, DHCP, DNS, ROLES };
static const char *const role[] = {"init", "network", "manager", "dhcp", "dns"};
static const char *path[] = {"/init", "/sbin/lepus-network", "/sbin/lepus-manager",
                             "/sbin/lepus-dhcp", "/sbin/lepus-dns"};
static const int uid[] = {0, 0, 0, 65532, 65533};
static char layout[24];
static int direct;
static const char *provider_lan, *provider_wan;
// Fixture images use one combined dnsmasq. Provider images use it for
// exactly one role, or no role when both workers are native.
static int external_role;

struct task {
  int pid, parent, uid, gid, nnp;
  long start, progress, pss;
  unsigned long inode;
};
struct sample {
  struct task tasks[ROLES];
  long observer, provider, used;
  int dnsmasq, proxy, clients, nginx;
};

static long now(void) { return boot_us() / 1000; }

// A pid can be reused. Never count a zombie or act on a replacement.
static long birth(int pid) {
  struct task_stat t;
  return task_stat(pid, &t) == 1 ? t.start : -1;
}

static int credentials(const char *buf, const char *key) {
  const char *p = strstr(buf, key);
  int real, effective, saved, fs;
  if (!p || sscanf(p + strlen(key), "%d%d%d%d", &real, &effective, &saved, &fs) != 4) return -1;
  return real == effective && saved == effective && fs == effective ? effective : -1;
}

static int inspect(struct task *t, int pid, int r) {
  char buf[4096], name[64];
  struct stat actual, file;
  snprintf(name, sizeof name, "/proc/%d/exe", pid);
  t->pid = pid;
  t->start = birth(pid);
  if (t->start < 0 || stat(name, &actual) || stat(path[r], &file)) return 0;
  if (actual.st_dev != file.st_dev || actual.st_ino != file.st_ino) return -1;
  t->inode = actual.st_ino;
  // A fixture can already have the final argv while still dropping
  // privileges. Its first progress marker follows the credential change.
  int fixture = r >= DHCP && !provider_lan;
  if (fixture) {
    if (proc(pid, "comm", buf, sizeof buf) < 0) return 0;
    size_t n = strlen(role[r]);
    if (strncmp(buf, role[r], n) || buf[n] != '-') return 0;
    char *end;
    t->progress = strtol(buf + n + 1, &end, 10);
    if (end == buf + n + 1 || strcmp(end, "\n") || t->progress > 4294967295L) return -1;
  }
  if (proc(pid, "status", buf, sizeof buf) < 0) return 0;
  t->parent = field(buf, "\nPPid:");
  t->uid = credentials(buf, "\nUid:");
  t->gid = credentials(buf, "\nGid:");
  t->nnp = field(buf, "\nNoNewPrivs:");
  if (!fixture) {
    t->progress = field(buf, "\nvoluntary_ctxt_switches:");
  } else {
    const char *groups = strstr(buf, "\nGroups:");
    if (!groups || groups[8 + strspn(groups + 8, " \t")] != '\n') return -1;
  }
  t->pss = pss(pid);
  // The new executable may already be visible before its first resident
  // pages. Keep zero samples out of the totals and rescan the entire tree.
  if (!t->inode || t->pss <= 0 || birth(pid) != t->start) return 0;
  int expected = fixture ? uid[r] : 0;
  return t->uid == expected && t->gid == expected && t->nnp == (r != INIT) && t->progress >= 0 ? 1 : -1;
}

// Verify the complete argv without logging any interface or address data.
static int provider_args(int r, const char *p, const char *end) {
  const char *args[6];
  for (int i = 0; i < 6; i++) {
    if (p == end) return 0;
    args[i] = p;
    p += strlen(p) + 1;
  }
  struct in_addr ip;
  if (p != end || strcmp(args[1], provider_lan) || inet_pton(AF_INET, args[2], &ip) != 1) return 0;
  if (r == DNS) {
    return !strcmp(args[0], "--pid-file=/run/dns.pid") && !strcmp(args[3], "board") &&
           (!strcmp(args[4], "lease") || inet_pton(AF_INET, args[4], &ip) == 1) &&
           !strcmp(args[5], provider_wan);
  }
  if (strcmp(args[0], "--pid-file=/run/dhcp.pid")) return 0;
  for (int i = 3; i < 6; i++)
    if (inet_pton(AF_INET, args[i], &ip) != 1) return 0;
  return 1;
}

// Verify all arguments including their NUL terminators. This excludes WAN
// callbacks even when they execute the same family binary as the controller.
static int identify(const char *exe, const char *args, int len) {
  if (len <= 0 || args[len - 1] || strcmp(args, exe)) return -1;
  const char *end = args + len, *arg = args + strlen(exe) + 1;
  if (arg == end) return !strcmp(exe, path[INIT]) ? INIT : -1;
  for (int r = NETWORK; r < ROLES; r++) {
    if (strcmp(exe, path[r]) || strcmp(arg, role[r])) continue;
    const char *tail = arg + strlen(arg) + 1;
    if (provider_lan && r >= DHCP)
      return r != external_role && provider_args(r, tail, end) ? r : -1;
    if (tail == end) return r;
  }
  return -1;
}

static int workers_match(const struct sample *s, int dhcp, int dns) {
  if (!provider_lan) return !dhcp && dns > 1 && dns == s->dnsmasq;
  if (dhcp <= 1 || dns <= 1 || dhcp == dns) return 0;
  if (external_role == ROLES && s->dnsmasq) return 0;
  return dhcp == (external_role == DHCP ? s->dnsmasq : s->tasks[DHCP].pid) &&
         dns == (external_role == DNS ? s->dnsmasq : s->tasks[DNS].pid);
}

// One serial request at a time. No sample survives a new census.
static struct sample current;

// Zero means a process is starting or exiting. Never emit a partial sample.
int mc_census(int disabled) {
  struct sample *s = &current;
  *s = (struct sample){0};
  char buf[4096];
  if (load("/proc/meminfo", buf, sizeof buf) < 0) return -1;
  long total = field(buf, "MemTotal:"), available = field(buf, "MemAvailable:");
  if (available < 0 || total < available) return -1;
  s->used = total - available;
  DIR *d = opendir("/proc");
  if (!d) return -1;
  int result = 1;
  struct dirent *entry;
  while ((entry = readdir(d))) {
    int pid = atoi(entry->d_name);
    if (pid < 1) continue;
    char exe[128], name[64];
    snprintf(name, sizeof name, "/proc/%d/exe", pid);
    int n = readlink(name, exe, sizeof exe - 1);
    if (n <= 0) {
      if (birth(pid) < 0) result = 0;
      continue;
    }
    exe[n] = 0;
    if (pid == getpid()) {
      s->observer = pss(pid);
      continue;
    }
    if (!strcmp(exe, "/usr/sbin/dnsmasq") || !strcmp(exe, "/usr/sbin/nginx")) {
      long kib = pss(pid);
      if (kib <= 0 || birth(pid) < 0) result = 0;
      s->provider += kib;
      if (!strcmp(exe, "/usr/sbin/dnsmasq")) {
        if (s->dnsmasq) { result = 0; break; }
        s->dnsmasq = pid;
      } else {
        s->nginx++;
        if (pid == pidfile("/run/nginx.pid")) s->proxy = pid;
      }
      continue;
    }
    int len = proc(pid, "cmdline", buf, sizeof buf);
    if (len <= 0) { result = 0; continue; }
    static const char wan[] = "udhcpc\0-f\0-p\0/run/wan.pid";
    int offset = strlen(buf) + 1;
    if (!strcmp(exe, "/bin/busybox") && len >= offset + (int)sizeof wan &&
        !memcmp(buf + offset, wan, sizeof wan)) s->clients++;
    int r = identify(exe, buf, len);
    if (r < 0) {
      // Do not publish during a short-lived callback or silently omit
      // a persistent unrecognized invocation of a service executable.
      if (!strncmp(exe, "/sbin/lepus", 11) || !strcmp(exe, "/init") ||
          (provider_lan && !strncmp(exe, "/usr/sbin/lepus-", 16))) result = 0;
      continue;
    }
    // A fork may still display its parent's executable just before exec.
    if ((r == INIT && pid != 1) ||
        (r != INIT && r < DHCP && (proc(pid, "status", buf, sizeof buf) < 0 ||
                                   field(buf, "\nPPid:") != 1))) {
      result = 0;
      continue;
    }
    struct task *t = &s->tasks[r];
    if (t->pid || (disabled && r == DHCP)) { result = -1; break; }
    int rc = inspect(t, pid, r);
    if (rc != 1) { result = rc; break; }
  }
  closedir(d);
  if (result != 1) return result;
  if (s->observer <= 0 || !s->proxy || s->nginx != 2 ||
      !workers_match(s, pidfile("/run/dhcp.pid"), pidfile("/run/dns.pid"))) return 0;
  for (int r = 0; r < ROLES; r++) {
    if ((disabled && r == DHCP) || (provider_lan && r == external_role)) continue;
    struct task *t = &s->tasks[r];
    int parent = r == INIT ? 0 : r < DHCP || direct ? 1 : s->tasks[NETWORK].pid;
    if (!t->pid || t->parent != parent || birth(t->pid) != t->start) return 0;
  }
  return 1;
}

void mc_snapshot(void) {
  const struct sample *s = &current;
  long total = 0;
  for (int r = 0; r < ROLES; r++) {
    const struct task *t = &s->tasks[r];
    if (!t->pid) continue;
    total += t->pss;
    dprintf(1, "MC1 role=%s exe=%s pid=%d ppid=%d start=%ld inode=%lu uid=%d gid=%d "
               "nnp=%d progress=%ld pss=%ld\n",
            role[r], path[r], t->pid, t->parent, t->start, t->inode, t->uid, t->gid,
            t->nnp, t->progress, t->pss);
  }
  dprintf(1, "MC1 snapshot layout=%s total=%ld provider=%ld observer=%ld used=%ld at=%ld dnsmasq=%d\n",
          layout, total, s->provider, s->observer, s->used, now(), s->dnsmasq);
}

// Inspect the guest WAN directly. Emit only normalized IPv4 fields.
int mc_wan_status(void) {
  struct ifaddrs *all;
  if (getifaddrs(&all)) return -1;
  dprintf(1, "init: wan-status\n");
  for (struct ifaddrs *it = all; it; it = it->ifa_next) {
    if (!it->ifa_addr || it->ifa_addr->sa_family != AF_INET || strcmp(it->ifa_name, "eth1")) continue;
    const struct sockaddr_in *ip = (void *)it->ifa_addr, *mask = (void *)it->ifa_netmask;
    dprintf(1, "owner: wan inet %s/%d\n", inet_ntoa(ip->sin_addr), __builtin_popcount(mask->sin_addr.s_addr));
  }
  freeifaddrs(all);
  FILE *routes = fopen("/proc/net/route", "r");
  if (!routes) return -1;
  char buf[256];
  while (fgets(buf, sizeof buf, routes)) {
    unsigned dst, gateway, flags;
    if (sscanf(buf, "eth1 %x %x %x", &dst, &gateway, &flags) == 3 && !dst && (flags & 1)) {
      struct in_addr addr = {.s_addr = gateway};
      dprintf(1, "owner: wan default via %s\n", inet_ntoa(addr));
    }
  }
  fclose(routes);
  if (load("/run/wan.servers", buf, sizeof buf) > 0) {
    struct in_addr addr;
    char ip[16];
    int end = 0;
    if (sscanf(buf, "server=%15[0-9.]@eth1%n", ip, &end) != 1 || !end ||
        strcmp(buf + end, "\n") || inet_pton(AF_INET, ip, &addr) != 1) return -1;
    dprintf(1, "owner: wan server=%s@eth1\n", inet_ntoa(addr));
  }
  dprintf(1, "owner: wan clients=%d\n", current.clients);
  return 0;
}

int mc_interrupt(int r, const char *command) {
  const struct sample *s = &current;
  if (r < NETWORK || r >= ROLES || s->tasks[r].pid <= 1) return -1;
  const struct task *t = &s->tasks[r];
  long fd = syscall(SYS_pidfd_open, t->pid, 0);
  if (fd < 0) return -1;
  int rc = -1;
  if (birth(t->pid) == t->start) {
    dprintf(1, "init: %s pid=%d\n", command, t->pid);
    int sig = !strcmp(command, "restart") ? SIGTERM : SIGKILL;
    rc = syscall(SYS_pidfd_send_signal, fd, sig, NULL, 0);
  }
  close(fd);
  if (rc) return -1;
  // Exit alone is insufficient. Wait for the old proc entry to disappear,
  // including both adopted workers when their controller dies.
  long end = now() + 4000;
  for (int i = r; i < ROLES; i++) {
    if (i != r && !(r == NETWORK && i >= DHCP)) continue;
    char name[64];
    snprintf(name, sizeof name, "/proc/%d", s->tasks[i].pid);
    for (;;) {
      if (access(name, F_OK) < 0) {
        int reason = errno;
        if (reason == ENOENT) break;
        // A proc lookup can race retirement. Require an absent entry,
        // even when a racing lookup can no longer find the task.
        if (reason != EINTR && reason != ESRCH) {
          dprintf(1, "MC1 proc lookup failed pid=%d errno=%d\n", s->tasks[i].pid, reason);
          return -1;
        }
      }
      if (now() >= end) {
        dprintf(1, "MC1 reap timeout pid=%d\n", s->tasks[i].pid);
        return -1;
      }
      usleep(5000);
    }
  }
  dprintf(1, "MC1 reaped role=%s pid=%d\n", role[r], t->pid);
  return 0;
}

static int contender(void *arg) {
  int *gate = arg;
  close(gate[1]);
  char go;
  if (read(gate[0], &go, 1) != 1 || getppid() != 1 ||
      prctl(PR_SET_NO_NEW_PRIVS, 1L, 0L, 0L, 0L)) return 126;
  int fd = open("/dev/null", O_RDONLY | O_CLOEXEC);
  if (fd < 0 || dup2(fd, 0) < 0) return 126;
  execl(path[NETWORK], path[NETWORK], role[NETWORK], (char *)NULL);
  return 127;
}

// CLONE_PARENT gives this single fixed contender the same parent as the
// incumbent. PID 1 reports its real wait status. Announce the pid before exec.
int mc_duplicate_owner(void) {
  int gate[2];
  if (pipe2(gate, O_CLOEXEC)) return -1;
  _Alignas(16) char stack[16384];
  int pid = clone(contender, stack + sizeof stack, CLONE_PARENT | SIGCHLD, gate);
  close(gate[0]);
  int rc = -1;
  if (pid > 1) {
    dprintf(1, "MC1 duplicate pid=%d\n", pid);
    if (write(gate[1], "x", 1) == 1) rc = 0;
  }
  close(gate[1]);
  return rc;
}

// Only the controller can publish worker intent. Exercise its four fixed
// transitions, including a withdrawal when the fixture is already absent.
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

void mc_dns_status(void) {
  dprintf(1, "init: dns-status\nowner: pids lan-dns=%d radio-dns=0 proxy=%d ap=0 station=0\n",
          current.dnsmasq, current.proxy);
}

// Before any observer work, hand PID 1 to the independent init.
int mc_start(char *out, int size) {
  if (getpid() != 1 || size < (int)sizeof layout) return -1;
  int child = fork();
  if (child > 0) execl("/init", "/init", (char *)NULL);
  if (child) return -1;
  long end = now() + 15000;
  while (access("/proc/1/status", R_OK) || access("/run", X_OK) || access("/dev/null", R_OK)) {
    if (now() > end) return -1;
    usleep(10000);
  }
  int n = load("/etc/lepus-layout", layout, sizeof layout);
  if (n < 2 || layout[n - 1] != '\n' || memchr(layout, 0, n)) return -1;
  layout[n - 1] = 0;
  memcpy(out, layout, n - 1);
  return n - 1;
}

int mc_setup(int parent_init, int external) {
  direct = parent_init;
  external_role = external;
  if (external) {
    provider_lan = getenv("OPENLEPUS_LAN");
    provider_wan = getenv("OPENLEPUS_WAN");
    if (!provider_lan || !provider_wan ||
        (strcmp(provider_lan, "eth0") && strcmp(provider_lan, "eth1")) ||
        strcmp(provider_wan, !strcmp(provider_lan, "eth0") ? "eth1" : "eth0")) return -1;
  }
  if (!strncmp(layout, "family", 6)) {
    path[NETWORK] = path[DHCP] = path[DNS] = "/sbin/lepus-net";
    path[MANAGER] = "/sbin/lepus-system";
  } else if (!strncmp(layout, "single", 6)) {
    for (int r = NETWORK; r < ROLES; r++) path[r] = "/sbin/lepus";
  }
  struct termios tty;
  if (tcgetattr(0, &tty)) return -1;
  tty.c_lflag = (tty.c_lflag & ~ECHO) | ICANON;
  return tcsetattr(0, TCSANOW, &tty);
}

int mc_read(char *buf, int size) {
  int n;
  do n = read(0, buf, size); while (n < 0 && errno == EINTR);
  return n > 0 && buf[n - 1] == '\n' && !memchr(buf, 0, n) ? n - 1 : -1;
}
