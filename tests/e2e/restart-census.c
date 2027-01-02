// Test-only PID 1 wrapper. Exec the original init and report live /proc entries
// from a separate child. The released archive never contains this fixture.
typedef unsigned long U;
static long sc(long n, long a, long b, long c, long d, long e, long f) {
  register long x0 __asm__("x0") = a, x1 __asm__("x1") = b,
    x2 __asm__("x2") = c, x3 __asm__("x3") = d,
    x4 __asm__("x4") = e, x5 __asm__("x5") = f, x8 __asm__("x8") = n;
  __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x3),
                   "r"(x4), "r"(x5), "r"(x8) : "memory");
  return x0;
}
static long read_file(const char *path, char *out, long capacity) {
  long fd = sc(56, -100, (long)path, 0, 0, 0, 0);
  if (fd < 0) return -1;
  long n = sc(63, fd, (long)out, capacity - 1, 0, 0, 0);
  sc(57, fd, 0, 0, 0, 0, 0);
  if (n >= 0) out[n] = 0;
  return n;
}
static int copy(char *out, const char *in) {
  int n = 0; while (in[n]) { out[n] = in[n]; n++; } return n;
}
static long number(const char *s) {
  long n = 0; int i = 0;
  while (s[i] >= '0' && s[i] <= '9') { n = n * 10 + s[i++] - '0'; }
  return i ? n : -1;
}
static int digits(char *out, long n) {
  char reverse[24]; int len = 0;
  do { reverse[len++] = '0' + n % 10; n /= 10; } while (n && len < 24);
  for (int i = 0; i < len; i++) out[i] = reverse[len-i-1];
  return len;
}
static long live(const char *pidfile) {
  char data[512], path[64];
  if (read_file(pidfile, data, sizeof(data)) <= 0) return -1;
  long pid = number(data);
  if (pid <= 1) return -1;
  int n = copy(path, "/proc/"); n += digits(path+n, pid);
  n += copy(path+n, "/stat"); path[n] = 0;
  if (read_file(path, data, sizeof(data)) <= 0 || number(data) != pid) return -1;
  // Exclude zombies. /proc/<pid>/stat comm may contain spaces and parentheses.
  int end = 0; for (int i = 0; data[i]; i++) if (data[i] == ')') end = i;
  if (!end || data[end+1] != ' ' || data[end+2] == 'Z') return -1;
  return pid;
}
// Suspend only the guest manager verified by its listener lock and argv.
// The production command must work without any response from this process.
static int suspend_manager(void) {
  struct { short type, whence; long start, len; int pid; } lock = { .type = 1 };
  long fd = sc(56, -100, (long)"/run/lepus-web.lock", 0, 0, 0, 0);
  if (fd < 0) return 0;
  long result = sc(25, fd, 5, (long)&lock, 0, 0, 0); // F_GETLK
  sc(57, fd, 0, 0, 0, 0, 0);
  if (result || lock.type != 1 || lock.pid <= 1) return 0;
  long handle = sc(434, lock.pid, 0, 0, 0, 0, 0);
  if (handle < 0) return 0;
  char data[64], path[64];
  int n = copy(path, "/proc/");
  n += digits(path+n, lock.pid);
  n += copy(path+n, "/cmdline"); path[n] = 0;
  const char expected[] = "/sbin/manager";
  int ok = read_file(path, data, sizeof(data)) == sizeof(expected);
  for (int i = 0; ok && i < (int)sizeof(expected); i++) ok = data[i] == expected[i];
  if (ok) ok = !sc(424, handle, 19, 0, 0, 0, 0); // pidfd_send_signal(SIGSTOP)
  sc(57, handle, 0, 0, 0, 0, 0);
  return ok;
}

static void report_workers(const char *prefix, long dns, long dhcp) {
  char line[100]; int n = copy(line, prefix);
  n += digits(line+n, dns); n += copy(line+n, " dhcp=");
  n += digits(line+n, dhcp); line[n++] = '\n';
  sc(64, 2, (long)line, n, 0, 0, 0);
}

static void invoke_cli(int mode) {
  const char *args[] = {"/sbin/service", "restart", mode == 6 ? "network" : mode == 4 ? "httpd" : mode == 5 ? "ntpd" : mode == 3 ? "manager" : "lan-dnsd", 0};
  const char *env[] = {0};
  long child = sc(220, 17, 0, 0, 0, 0, 0);
  if (!child) {
    if (mode == 1 && (sc(144, 65534, 0, 0, 0, 0, 0) ||
                         sc(146, 65534, 0, 0, 0, 0, 0)))
      sc(93, 125, 0, 0, 0, 0, 0);
    sc(221, (long)args[0], (long)args, (long)env, 0, 0, 0);
    sc(93, 127, 0, 0, 0, 0, 0);
  }
  int status = -1;
  if (child > 0 && sc(260, child, (long)&status, 0, 0, 0, 0) == child &&
      status == (mode == 1 || mode == 2 ? 256 : 0)) {
    const char root[] = "RESTART-CLI PASS\n";
    if (mode == 1) {
      // Read both workers after wait4, even when the change stream is idle.
      long dns = live("/run/dns.pid"), dhcp = live("/run/dhcp.pid");
      if (dns > 0 && dhcp > 0) {
        report_workers("RESTART-UNPRIV DENIED dns=", dns, dhcp);
        return;
      }
      const char missing[] = "RESTART-CLI MISSING\n";
      sc(64, 2, (long)missing, sizeof(missing)-1, 0, 0, 0);
      return;
    }
    const char busy[] = "RESTART-CLI BUSY\n";
    const char *result = mode == 2 ? busy : root;
    int length = mode == 2 ? sizeof(busy)-1 : sizeof(root)-1;
    sc(64, 2, (long)result, length, 0, 0, 0);
  } else {
    const char result[] = "RESTART-CLI FAIL\n";
    sc(64, 2, (long)result, sizeof(result)-1, 0, 0, 0);
  }
}
static void observe(void) {
  long previous_https = -1, previous_ntp = -1;
  long previous_dns = -1, previous_dhcp = -1;
  long lease = -1;
  long delay[2] = {0, 200000000};
  for (;;) {
    struct { int fd; short events, returned; } input = {0, 1, 0};
    long immediate[2] = {0, 0};
    if (sc(73, (long)&input, 1, (long)immediate, 0, 0, 0) > 0 &&
        (input.returned & 1)) {
      char request[16];
      long n = sc(63, 0, (long)request, sizeof(request), 0, 0, 0);
      for (long i = 0; i < n; i++) {
        if (request[i] == 'c') invoke_cli(6);
        if (request[i] == 'h') invoke_cli(4);
        if (request[i] == 'n') invoke_cli(5);
        if (request[i] == 'r') invoke_cli(0);
        if (request[i] == 'm') {
          if (suspend_manager()) invoke_cli(3);
          else {
            const char fail[] = "RESTART-CLI FAIL\n";
            sc(64, 2, (long)fail, sizeof(fail)-1, 0, 0, 0);
          }
        }
        if (request[i] == 'u') invoke_cli(1);
        if (request[i] == 'b') invoke_cli(2);
        if (request[i] == 'l') {
          if (lease < 0) {
            lease = sc(56, -100, (long)"/run/lepus-change.lock", 0x80042, 0600, 0, 0);
            if (lease >= 0 && sc(32, lease, 6, 0, 0, 0, 0)) {
              sc(57, lease, 0, 0, 0, 0, 0); lease = -1;
            }
          }
          const char pass[] = "RESTART-LOCK HELD\n", fail[] = "RESTART-LOCK FAIL\n";
          sc(64, 2, (long)(lease >= 0 ? pass : fail), sizeof(pass)-1, 0, 0, 0);
        }
        if (request[i] == 'x') {
          if (lease >= 0) sc(57, lease, 0, 0, 0, 0, 0);
          lease = -1;
          const char done[] = "RESTART-LOCK RELEASED\n";
          sc(64, 2, (long)done, sizeof(done)-1, 0, 0, 0);
        }
      }
    }
    long dns = live("/run/dns.pid"), dhcp = live("/run/dhcp.pid");
    if (dns > 0 && dhcp > 0 && (dns != previous_dns || dhcp != previous_dhcp)) {
      report_workers("RESTART-CENSUS dns=", dns, dhcp);
      previous_dns = dns; previous_dhcp = dhcp;
    }
    long https = live("/run/https.pid"), ntp = live("/run/ntp.pid");
    if (https > 0 && ntp > 0 && (https != previous_https || ntp != previous_ntp)) {
      char line[100]; int n = copy(line, "RESTART-AUX https=");
      n += digits(line+n, https); n += copy(line+n, " ntp=");
      n += digits(line+n, ntp); line[n++] = '\n';
      sc(64, 2, (long)line, n, 0, 0, 0);
      previous_https = https; previous_ntp = ntp;
    }
    sc(101, (long)delay, 0, 0, 0, 0, 0);
  }
}
void start(long *stack) {
  long argc = stack[0];
  char **argv = (char **)(stack + 1), **env = argv + argc + 1;
  long child = sc(220, 17, 0, 0, 0, 0, 0);
  if (!child) { observe(); sc(93, 0, 0, 0, 0, 0, 0); }
  argv[0] = "/init";
  if (child < 0)
    sc(93, 127, 0, 0, 0, 0, 0);
  sc(221, (long)"/init", (long)argv, (long)env, 0, 0, 0);
  sc(93, 127, 0, 0, 0, 0, 0);
  __builtin_unreachable();
}
__attribute__((naked, noreturn)) void _start(void) { __asm__ volatile("mov x0, sp\nb start"); }
