#include <sys/prctl.h>

// The caller lends a NUL-terminated task name for this call only.
int openlepus_fixture_name(const char *name) {
  return prctl(PR_SET_NAME, name, 0L, 0L, 0L);
}
