// PID 1 for the isolated disk tests. Run identical VFS checks on both filesystems.
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/reboot.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/wait.h>
#include <unistd.h>

#define BLOCK 131072
#define LENGTH (BLOCK + 1)

static _Noreturn void power_off(void) {
  reboot(RB_POWER_OFF);
  for (;;) pause();
}

static _Noreturn void failure(int line, const char *check) {
  dprintf(2, "LEPUSFS FAIL line=%d check=%s errno=%d\n", line, check, errno);
  if (getpid() == 1) power_off();
  _exit(1);
}

#define CHECK(test) do { if (!(test)) failure(__LINE__, #test); } while (0)

static void wait_ok(pid_t child) {
  int status;
  CHECK(child > 0 && waitpid(child, &status, 0) == child);
  CHECK(WIFEXITED(status) && WEXITSTATUS(status) == 0);
}

static void directory(const char *disk) {
  DIR *dir = opendir("/mnt/data");
  CHECK(dir);
  unsigned seen = 0;
  struct dirent *entry;
  errno = 0;
  while ((entry = readdir(dir))) {
    const char *name = entry->d_name;
    if (!strcmp(name, ".") || !strcmp(name, "..")) continue;
    unsigned bit = !strcmp(name, "current") ? 1 : !strcmp(name, "span") ? 2 :
                   !strcmp(name, "empty") ? 4 : !strcmp(name, "sub") ? 8 : 0;
    CHECK(bit && !(bit & seen));
    seen |= bit;
  }
  CHECK(!errno && seen == 15 && closedir(dir) == 0);
  struct stat st;
  CHECK(stat("/mnt/data/span", &st) == 0 && st.st_mode == (S_IFREG | 0640));
  CHECK(st.st_size == LENGTH && !st.st_uid && !st.st_gid && !st.st_mtime);
  CHECK(stat("/mnt/data/sub", &st) == 0 && S_ISDIR(st.st_mode));
  CHECK(lstat("/mnt/data/current", &st) == 0 && S_ISLNK(st.st_mode));
  char buf[16] = {0};
  const char *target = *disk == 'a' ? "../a-name" : "../b-name";
  CHECK(readlink("/mnt/data/current", buf, sizeof(buf)) == 9 && !strcmp(buf, target));
  int fd = open("/mnt/data/current", O_RDONLY);
  CHECK(fd >= 0 && read(fd, buf, sizeof(buf)) == 6 && close(fd) == 0);
  CHECK(!memcmp(buf, *disk == 'a' ? "disk-a" : "disk-b", 6));
  CHECK(open(*disk == 'a' ? "/mnt/b-name" : "/mnt/a-name", O_RDONLY) == -1 && errno == ENOENT);
  fd = open("/mnt/data/empty", O_RDONLY);
  CHECK(fd >= 0 && read(fd, buf, 1) == 0 && close(fd) == 0);
  printf("LEPUSFS disk-%s directory, modes, symlink, empty and ENOENT ok\n", disk);
}

static unsigned char pattern(int i) {
  return i % 251;
}

static void read_span(void) {
  int fd = open("/mnt/data/span", O_RDONLY);
  unsigned char buf[4];
  CHECK(fd >= 0 && pread(fd, buf, sizeof(buf), BLOCK - 1) == 2);
  if (buf[0] != pattern(BLOCK - 1) || buf[1] != pattern(BLOCK))
    failure(__LINE__, "cross-block content");
  CHECK(pread(fd, buf, 1, LENGTH) == 0 && pread(fd, buf, 1, 1LL << 32) == 0);
  CHECK(read(fd, buf, 2) == 2 && buf[0] == 0 && buf[1] == 1);
  unsigned char *map = mmap(NULL, LENGTH, PROT_READ | PROT_WRITE, MAP_PRIVATE, fd, 0);
  CHECK(map != MAP_FAILED);
  for (int i = 0; i < LENGTH; i++) CHECK(map[i] == pattern(i));
  CHECK(map[LENGTH] == 0);
  map[1] = 0;
  CHECK(pread(fd, buf, 1, 1) == 1 && buf[0] == 1);
  CHECK(munmap(map, LENGTH) == 0 && close(fd) == 0);
}

static void regular(const char *disk) {
  directory(disk);
  CHECK(open("/mnt/data/span", O_WRONLY) == -1 && errno == EROFS);
  CHECK(unlink("/mnt/data/empty") == -1 && errno == EROFS);
  CHECK(mkdir("/mnt/new", 0700) == -1 && errno == EROFS);
  // Start with both files open. Repeated pread must preserve each offset.
  int span = open("/mnt/data/span", O_RDONLY);
  int current = open("/mnt/data/current", O_RDONLY);
  CHECK(span >= 0 && current >= 0);
  pid_t reader = fork();
  CHECK(reader >= 0);
  int fd = reader ? span : current;
  const char *expected = reader ? "\0\1\2" : "dis";
  char data[3];
  for (int i = 0; i < 256; i++)
    CHECK(pread(fd, data, 3, 0) == 3 && !memcmp(data, expected, 3));
  CHECK(read(fd, data, 3) == 3 && !memcmp(data, expected, 3));
  CHECK(close(span) == 0 && close(current) == 0);
  read_span();
  if (reader == 0) {
    _exit(0);
  }
  wait_ok(reader);
  puts("LEPUSFS cross-block pread, EOF, mmap, private writes and concurrent reads ok");
  pid_t child = fork();
  if (child == 0) {
    CHECK(chdir("/mnt") == 0 && chroot(".") == 0);
    execl("/sbin/init", "init", (char *)NULL);
    _exit(127);
  }
  wait_ok(child);
}

static void corrupt_group(const char *path) {
  int fd = open(path, O_RDONLY);
  char byte;
  CHECK(fd >= 0 && read(fd, &byte, 1) == -1 && errno == EIO);
  CHECK(close(fd) == 0);
  // The decoder must still serve an unrelated file after the failed read.
  read_span();
  puts("LEPUSFS corrupt group EIO and recovery ok");
}

static void worked_example(void) {
  int fd = open("/mnt/l", O_RDONLY);
  char buf[8];
  CHECK(fd >= 0 && read(fd, buf, sizeof(buf)) == 5 && !memcmp(buf, "BBBBB", 5));
  CHECK(close(fd) == 0);
  fd = open("/mnt/a", O_RDONLY);
  CHECK(fd >= 0);
  const char *map = mmap(NULL, 3, PROT_READ, MAP_PRIVATE, fd, 0);
  CHECK(map != MAP_FAILED && !memcmp(map, "AAA\0", 4));
  CHECK(munmap((void *)map, 3) == 0 && close(fd) == 0);
  puts("LEPUSFS shared group and EOF padding ok");
}

// Bound the guest and keep anonymous pages resident across successive mounts.
// Leaking the per-mount XZ workspace would exhaust this guest within the loop.
static void repeated_mounts(void) {
  size_t bytes = 32 * 1024 * 1024;
  volatile char *hold = mmap(NULL, bytes, PROT_READ | PROT_WRITE,
                             MAP_ANONYMOUS | MAP_PRIVATE, -1, 0);
  CHECK(hold != MAP_FAILED);
  for (size_t i = 0; i < bytes; i += 4096) hold[i] = 1;
  for (int i = 0; i < 24; i++) {
    CHECK(mount("/dev/vda", "/mnt", "lepusfs", MS_RDONLY, NULL) == 0);
    read_span();
    CHECK(umount("/mnt") == 0);
  }
  CHECK(munmap((void *)hold, bytes) == 0);
  puts("LEPUSFS 24 constrained mounts ok");
}

int main(int argc, char **argv) {
  CHECK(getpid() == 1 && argc == 3);
  setvbuf(stdout, NULL, _IONBF, 0);
  const char *type = argv[1], *mode = argv[2];
  int lepus = !strcmp(type, "lepusfs");
  CHECK(mount("dev", "/dev", "devtmpfs", 0, NULL) == 0);
  if (!strcmp(mode, "pressure")) {
    repeated_mounts();
    puts("LEPUSFS DISK PASS");
    power_off();
  }
  int result = mount("/dev/vda", "/mnt", type, MS_RDONLY, NULL);
  if (!strcmp(mode, "reject")) {
    CHECK(result == -1 && errno == EINVAL);
    puts("LEPUSFS malformed metadata rejected");
  } else {
    CHECK(result == 0);
    struct statfs fs;
    CHECK(statfs("/mnt", &fs) == 0 && fs.f_type == (lepus ? 0x4c504653 : 0x73717368));
    printf("LEPUSFS mounted /dev/vda on /mnt type=%s\n", type);
    if (!strcmp(mode, "worked")) {
      worked_example();
    } else if (!strcmp(mode, "raw") || !strcmp(mode, "xz")) {
      corrupt_group(*mode == 'r' ? "/mnt/a-name" : "/mnt/bin/busybox");
    } else {
      regular(mode);
      if (lepus) CHECK(mount(NULL, "/mnt", NULL, MS_REMOUNT, NULL) == -1);
      CHECK(open("/mnt/data/span", O_RDWR) == -1 && errno == EROFS);
      CHECK(umount("/mnt") == 0);
      // LepusFS must stay read-only even if the caller omits MS_RDONLY.
      CHECK(mount("/dev/vda", "/mnt", type, lepus ? 0 : MS_RDONLY, NULL) == 0);
      CHECK(open("/mnt/data/span", O_WRONLY) == -1 && errno == EROFS);
      read_span();
      puts("LEPUSFS read-only and remount ok");
    }
    CHECK(umount("/mnt") == 0);
  }
  puts("LEPUSFS DISK PASS");
  power_off();
}
