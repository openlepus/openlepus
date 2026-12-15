// Static ARM64 ELF, present only on the disk. Also tests boot without an initrd.
#define _GNU_SOURCE
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/reboot.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <sys/wait.h>
#include <unistd.h>

int main(void) {
  struct statfs fs;
  char data[16] = {0};
  int fd = open("/data/current", O_RDONLY);
  if (fd < 0 || read(fd, data, sizeof(data)) != 6 || close(fd) ||
      (strcmp(data, "disk-a") && strcmp(data, "disk-b")) ||
      statfs("/", &fs) || !(fs.f_flags & ST_RDONLY)) return 1;
  dprintf(1, "LEPUSFS static ELF pid=%d magic=%lx %s\n",
          getpid(), (unsigned long)fs.f_type, data);
  // The dynamic loader, libc symlink and BusyBox must all come from this root.
  pid_t child = fork();
  if (child == 0) {
    execl("/bin/busybox", "busybox", "sha256sum", "-c", "/manifest", (char *)NULL);
    _exit(127);
  }
  int status;
  if (child < 0 || waitpid(child, &status, 0) != child ||
      !WIFEXITED(status) || WEXITSTATUS(status)) return 1;
  dprintf(1, "LEPUSFS dynamic ELF and SHA256 PASS\n");
  if (getpid() != 1) return 0;
  dprintf(1, "LEPUSFS ROOT PASS\n");
  reboot(RB_POWER_OFF);
  return 1;
}
