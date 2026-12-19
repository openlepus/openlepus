#include <sys/timex.h>
#include <errno.h>
#include <string.h>

int openlepus_slew_microseconds(long long us) {
  struct timex tx;
  memset(&tx, 0, sizeof tx);
  tx.modes = ADJ_OFFSET_SINGLESHOT;
  tx.offset = (long)us;
  if (adjtimex(&tx) < 0) return errno;
  return 0;
}
