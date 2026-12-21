typedef unsigned long U;
static long sc(long n, long a, long b, long c, long d, long e, long f) {
  register long x0 __asm__("x0") = a, x1 __asm__("x1") = b,
                   x2 __asm__("x2") = c, x3 __asm__("x3") = d,
                   x4 __asm__("x4") = e, x5 __asm__("x5") = f,
                   x8 __asm__("x8") = n;
  __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x3),
                   "r"(x4), "r"(x5), "r"(x8) : "memory");
  return x0;
}
static int run(const char *path, const char *arg0, const char *arg1,
               const char *marker) {
  const char *args[] = {arg0, arg1, 0};
  const char *env[] = {marker, 0};
  long child = sc(220, 17, 0, 0, 0, 0, 0);
  if (!child) {
    sc(221, (long)path, (long)args, (long)env, 0, 0, 0);
    sc(93, 127, 0, 0, 0, 0, 0);
  }
  int status = -1;
  return child > 0 && sc(260, child, (long)&status, 0, 0, 0, 0) == child
             ? status >> 8
             : -1;
}
static int forged_worker(void) {
  const char *args[] = {"/sbin/dhcpd", "--pid-file=/run/dhcp.pid", "lan0",
                        "10.42.0.1", "255.255.255.0", "10.42.0.100",
                        "10.42.0.150", 0};
  const char *env[] = {"OPENLEPUS_ROLE=router", "OPENLEPUS_SERVICES=native",
                       "OPENLEPUS_LAN=lan0", "OPENLEPUS_WAN=wan", 0};
  long child = sc(220, 17, 0, 0, 0, 0, 0);
  if (!child) {
    if (sc(167, 38, 1, 0, 0, 0, 0) != 0)
      sc(93, 127, 0, 0, 0, 0, 0);
    // A valid-looking argv is executed through a different hard-link path.
    sc(221, (long)"/bin/uptime", (long)args, (long)env, 0, 0, 0);
    sc(93, 127, 0, 0, 0, 0, 0);
  }
  int status = -1;
  return child > 0 && sc(260, child, (long)&status, 0, 0, 0, 0) == child
             ? status >> 8
             : -1;
}
static void check(void) {
  long ts[2] = {12, 0};
  sc(101, (long)ts, 0, 0, 0, 0, 0);
  int ok = run("/bin/uptime", "/bin/uptime", 0, 0) == 0 &&
           run("/bin/lsh", "/bin/lsh", 0, 0) != 0 &&
           run("/bin/cat", "/bin/cat", "/etc/shadow", 0) == 2 &&
           run("/bin/ls", "/bin/ls", "/proc", 0) == 0 &&
           run("/bin/cat", "/bin/cat", "/proc/uptime", 0) == 0 &&
           run("/bin/tail", "/bin/tail", "/proc/1/net/route", 0) == 0 &&
           forged_worker() == 64 &&
           run("/bin/uptime", "/bin/uptime", 0,
               "OPENLEPUS_WAN_CLIENT_ID=partial") == 64;
  const char pass[] = "DIRECT-ENTRY: PASS\n";
  const char fail[] = "DIRECT-ENTRY: FAIL\n";
  sc(64, 2, (long)(ok ? pass : fail), sizeof(pass) - 1, 0, 0, 0);
}
void start(long *stack) {
  long argc = stack[0];
  char **argv = (char **)(stack + 1), **env = argv + argc + 1;
  long child = sc(220, 17, 0, 0, 0, 0, 0);
  if (!child) { check(); sc(93, 0, 0, 0, 0, 0, 0); }
  sc(38, -100, (long)"/init", -100, (long)"/init.wrapper", 0, 0);
  sc(38, -100, (long)"/init.real", -100, (long)"/init", 0, 0);
  sc(221, (long)"/init", (long)argv, (long)env, 0, 0, 0);
  sc(93, 127, 0, 0, 0, 0, 0);
  __builtin_unreachable();
}
__attribute__((naked, noreturn)) void _start(void) {
  __asm__ volatile("mov x0, sp\nb start");
}
