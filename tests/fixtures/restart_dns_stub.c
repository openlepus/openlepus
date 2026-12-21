// Disposable host-namespace fixture: no sockets, packets or device writes.
#include <stdio.h>
#include <unistd.h>

int main(void) {
  FILE *pid = fopen("/run/dns.pid", "w");
  if (!pid) return 1;
  if (fprintf(pid, "%ld\n", (long)getpid()) < 0 || fclose(pid)) return 1;
  if (write(STDOUT_FILENO, "1", 1) != 1) return 1;
  char buffer[64];
  while (read(STDIN_FILENO, buffer, sizeof buffer) > 0) {}
  unlink("/run/dns.pid");
  return 0;
}
