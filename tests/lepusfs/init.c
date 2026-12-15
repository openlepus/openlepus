// Independent PID 1 for the diskless ARM64 test. Only Linux syscalls reach LepusFS.
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/wait.h>
#include <unistd.h>

static _Noreturn void power_off(void) {
  reboot(RB_POWER_OFF);
  dprintf(2, "LEPUSFS FAIL poweroff errno=%d\n", errno);
  for (;;) pause();
}

static _Noreturn void fail(int line, const char *check) {
  dprintf(2, "LEPUSFS FAIL line=%d check=%s errno=%d\n", line, check, errno);
  if (getpid() == 1) power_off();
  _exit(1);
}

#define CHECK(test) do { if (!(test)) fail(__LINE__, #test); } while (0)

static void directory(void) {
  struct statfs fs;
  CHECK(statfs("/mnt", &fs) == 0 && fs.f_type == 0x4c504653);
  DIR *dir = opendir("/mnt");
  CHECK(dir != NULL);
  unsigned seen = 0;
  struct dirent *entry;
  errno = 0;
  while ((entry = readdir(dir)) != NULL) {
    const char *name = entry->d_name;
    if (!strcmp(name, ".") || !strcmp(name, "..")) continue;
    unsigned bit = !strcmp(name, "hello") ? 1 : !strcmp(name, "alternate") ? 2 :
                   !strcmp(name, "invalid") ? 4 : 0;
    CHECK(bit && !(seen & bit));
    seen |= bit;
  }
  CHECK(errno == 0 && seen == 7);
  CHECK(closedir(dir) == 0);
  struct stat st;
  CHECK(stat("/mnt/hello", &st) == 0 && S_ISREG(st.st_mode) && st.st_size == 8);
  puts("LEPUSFS directory and stat ok");
}

static void contents(const char *path, const char *expected) {
  char data[16];
  int fd = open(path, O_RDONLY);
  CHECK(fd >= 0);
  ssize_t n = read(fd, data, sizeof(data));
  CHECK(n == (ssize_t)strlen(expected) && !memcmp(data, expected, n));
  CHECK(read(fd, data, 1) == 0);
  CHECK(close(fd) == 0);
  printf("LEPUSFS read %s = %.*s\n", path, (int)n, data);
}

static void offsets(void) {
  char data[8];
  int fd = open("/mnt/hello", O_RDONLY);
  CHECK(fd >= 0);
  CHECK(pread(fd, data, 3, 2) == 3 && !memcmp(data, "ABB", 3));
  CHECK(pread(fd, data, sizeof(data), 7) == 1 && data[0] == 'B');
  CHECK(pread(fd, data, 1, 8) == 0);
  CHECK(pread(fd, data, 1, 1LL << 32) == 0);
  // Positional reads must leave the sequential offset at zero.
  for (int i = 0; i < 8; i += 2) CHECK(read(fd, data + i, 2) == 2);
  CHECK(!memcmp(data, "AAABBBBB", 8));
  CHECK(read(fd, data, 1) == 0);
  CHECK(close(fd) == 0);
  puts("LEPUSFS short reads, cross-run pread and EOF ok");
}

static void errors(void) {
  CHECK(open("/mnt/missing", O_RDONLY) == -1 && errno == ENOENT);
  CHECK(open("/mnt/hello", O_WRONLY) == -1 && errno == EROFS);
  char byte;
  int fd = open("/mnt/invalid", O_RDONLY);
  CHECK(fd >= 0);
  CHECK(read(fd, &byte, 1) == -1 && errno == EIO);
  CHECK(close(fd) == 0);
  puts("LEPUSFS ENOENT EROFS EIO ok");
}

static void readers(void) {
  int gate[2], ready[2];
  CHECK(pipe(gate) == 0 && pipe(ready) == 0);
  for (int i = 0; i < 2; i++) {
    pid_t pid = fork();
    CHECK(pid >= 0);
    if (pid == 0) {
      char data[8];
      CHECK(close(gate[1]) == 0 && close(ready[0]) == 0);
      int fd = open(i ? "/mnt/alternate" : "/mnt/hello", O_RDONLY);
      CHECK(fd >= 0);
      CHECK(close(ready[1]) == 0);
      CHECK(read(gate[0], data, 1) == 0);
      for (int j = 0; j < 256; j++) {
        CHECK(pread(fd, data, 3, 1) == 3);
        CHECK(!memcmp(data, i ? "XYY" : "AAB", 3));
      }
      _exit(0);
    }
  }
  // EOF on ready means both children have opened their files. Release both.
  char byte;
  CHECK(close(ready[1]) == 0 && read(ready[0], &byte, 1) == 0);
  CHECK(close(ready[0]) == 0);
  CHECK(close(gate[0]) == 0 && close(gate[1]) == 0);
  for (int i = 0; i < 2; i++) {
    int status;
    CHECK(wait(&status) > 0 && WIFEXITED(status) && WEXITSTATUS(status) == 0);
  }
  puts("LEPUSFS two readers, 256 reads each ok");
}

int main(void) {
  CHECK(getpid() == 1);
  setvbuf(stdout, NULL, _IONBF, 0);
  CHECK(mount("none", "/mnt", "lepusfs", MS_RDONLY, NULL) == 0);
  directory();
  contents("/mnt/hello", "AAABBBBB");
  contents("/mnt/alternate", "XXYYY");
  offsets();
  errors();
  readers();
  CHECK(umount("/mnt") == 0);
  // The filesystem itself must stay read-only even without MS_RDONLY.
  CHECK(mount("none", "/mnt", "lepusfs", 0, NULL) == 0);
  CHECK(open("/mnt/hello", O_WRONLY) == -1 && errno == EROFS);
  CHECK(mount("none", "/mnt", "lepusfs", MS_REMOUNT, NULL) == 0);
  CHECK(open("/mnt/hello", O_WRONLY) == -1 && errno == EROFS);
  contents("/mnt/hello", "AAABBBBB");
  CHECK(umount("/mnt") == 0);
  puts("LEPUSFS remount ok");
  puts("LEPUSFS PASS");
  power_off();
}
