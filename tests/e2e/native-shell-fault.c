typedef unsigned long U;
static long sc(long n, long a, long b, long c, long d, long e, long f) {
  register long x0 __asm__("x0") = a, x1 __asm__("x1") = b,
                   x2 __asm__("x2") = c, x3 __asm__("x3") = d,
                   x4 __asm__("x4") = e, x5 __asm__("x5") = f,
                   x8 __asm__("x8") = n;
  __asm__ volatile("svc #0"
                   : "+r"(x0)
                   : "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x8)
                   : "memory");
  return x0;
}
static int eq(const char *a, const char *b) {
  while (*a && *a == *b)
    a++, b++;
  return *a == *b;
}
static void delay(int sec) {
  long ts[2] = {sec, 0};
  sc(101, (long)ts, 0, 0, 0, 0, 0);
}
// The native shell reads its context only after receiving Enter. Arm the
// watch before the host can wake it. A slow boot must never spend a timer
// intended for an interactive test. These are Linux arm64 syscall numbers.
static int entered(void) {
  int fd = sc(26, 04000, 0, 0, 0, 0, 0); // inotify_init1(O_NONBLOCK)
  if (fd < 0)
    return 0;
  int wd = sc(27, fd, (long)"/run/lepus-console-context", 0x10, 0, 0, 0);
  if (wd >= 0) {
    const char msg[] = "FAULT-INJECT ARMED\n";
    sc(64, 2, (long)msg, sizeof(msg) - 1, 0, 0, 0);
    for (int i = 0; i < 90; i++) {
      int event[4];
      long n = sc(63, fd, (long)event, sizeof(event), 0, 0, 0);
      if (n == sizeof(event) && event[0] == wd && (event[1] & 0x10)) {
        sc(57, fd, 0, 0, 0, 0, 0);
        return 1; // IN_CLOSE_NOWRITE
      }
      if (n != -11) // EAGAIN
        break;
      delay(1);
    }
  }
  sc(57, fd, 0, 0, 0, 0, 0);
  return 0;
}
static void fault(void) {
  char entries[4096], path[64], buf[256];
  for (int round = 0; round < 120; round++) {
    int dir = sc(56, -100, (long)"/proc", 0, 0, 0, 0);
    if (dir >= 0) {
      long n;
      while ((n = sc(61, dir, (long)entries, sizeof(entries), 0, 0, 0)) > 0) {
        for (long off = 0; off < n;) {
          unsigned short len = *(unsigned short *)(entries + off + 16);
          char *name = entries + off + 19;
          off += len;
          int pid = 0, i = 0;
          while (name[i] >= '0' && name[i] <= '9' && i < 10) {
            pid = pid * 10 + name[i] - '0';
            i++;
          }
          if (!i || name[i] || pid < 2)
            continue;
          const char *prefix = "/proc/", *suffix = "/cmdline";
          int k = 0;
          for (int j = 0; prefix[j]; j++)
            path[k++] = prefix[j];
          for (int j = 0; j < i; j++)
            path[k++] = name[j];
          for (int j = 0; suffix[j]; j++)
            path[k++] = suffix[j];
          path[k] = 0;
          int fd = sc(56, -100, (long)path, 0, 0, 0, 0);
          if (fd < 0)
            continue;
          long count = sc(63, fd, (long)buf, sizeof(buf) - 1, 0, 0, 0);
          sc(57, fd, 0, 0, 0, 0, 0);
          if (count <= 0)
            continue;
          buf[count] = 0;
#ifdef TARGET_MANAGER
          if (eq(buf, "/sbin/manager")) {
#else
          if (eq(buf, "-lsh") || eq(buf, "/bin/lsh") || eq(buf, "lsh")) {
#endif
            if (!entered())
              return;
            // Allow the shell to finish drawing its first prompt.
            delay(1);
#ifdef TARGET_MANAGER
            if (sc(129, pid, 19, 0, 0, 0, 0) == 0) {
              const char msg[] = "FAULT-INJECT MANAGER PAUSED\n";
              sc(64, 2, (long)msg, sizeof(msg) - 1, 0, 0, 0);
              delay(8);
            }
#endif
            if (sc(129, pid, 9, 0, 0, 0, 0) == 0) {
#ifdef TARGET_MANAGER
              const char msg[] = "FAULT-INJECT MANAGER SIGKILL delivered\n";
#else
              const char msg[] = "FAULT-INJECT SIGKILL delivered\n";
#endif
              sc(64, 2, (long)msg, sizeof(msg) - 1, 0, 0, 0);
            }
            sc(57, dir, 0, 0, 0, 0, 0);
            return;
          }
        }
      }
      sc(57, dir, 0, 0, 0, 0, 0);
    }
    delay(1);
  }
}
void start(long *stack) {
  long argc = stack[0];
  char **argv = (char **)(stack + 1), **env = argv + argc + 1;
  long child = sc(220, 17, 0, 0, 0, 0, 0);
  if (child == 0) {
    fault();
    sc(93, 0, 0, 0, 0, 0, 0);
  }
  sc(38, -100, (long)"/init", -100, (long)"/init.wrapper", 0, 0);
  sc(38, -100, (long)"/init.real", -100, (long)"/init", 0, 0);
  sc(221, (long)"/init", (long)argv, (long)env, 0, 0, 0);
  sc(93, 127, 0, 0, 0, 0, 0);
  __builtin_unreachable();
}
__attribute__((naked, noreturn)) void _start(void) {
  __asm__ volatile("mov x0, sp\nb start");
}
