// Zephyr 4.3 minimal libc only supplies the bounded comparison.
#include <string.h>
#include <strings.h>
static inline int strcasecmp(const char *a, const char *b) {
  return strncasecmp(a, b, strlen(a) + 1);
}
