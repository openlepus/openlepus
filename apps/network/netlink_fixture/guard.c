#include <sys/mount.h>
#include <unistd.h>

// This fixture may mutate network state only as PID 1 in a dedicated guest.
int openlepus_netlink_fixture_guard(void) {
  if (getpid() != 1) return -1;
  return mount("proc", "/proc", "proc", 0, 0);
}
