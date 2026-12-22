#include <stdlib.h>
#include <moonbit.h>
#include <sys/types.h>
#include <sys/time.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <net/if.h>
#include <net/bpf.h>
#include <unistd.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <time.h>
int64_t millis(void) {
  struct timespec t;
  if (clock_gettime(CLOCK_MONOTONIC, &t))
    return -1;
  return t.tv_sec * 1000 + t.tv_nsec / 1000000;
}
int open_link(void) {
  int fd = open("/dev/bpf", O_RDWR | O_NONBLOCK);
  struct ifreq i = {.ifr_name = "vtnet0"};
  unsigned one = 1, dir = BPF_D_IN, sz = 4096;
  struct bpf_insn ins[] = {BPF_STMT(BPF_LD | BPF_H | BPF_ABS, 12),
                           BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, 0x806, 0, 1),
                           BPF_STMT(BPF_RET | BPF_K, 42),
                           BPF_STMT(BPF_RET | BPF_K, 0)};
  struct bpf_program p = {4, ins};
  if (fd < 0 || ioctl(fd, BIOCSBLEN, &sz) || sz > 4096 ||
      ioctl(fd, BIOCSETIF, &i) || ioctl(fd, BIOCIMMEDIATE, &one) ||
      ioctl(fd, BIOCSDIRECTION, &dir) || ioctl(fd, BIOCSETF, &p) ||
      ioctl(fd, BIOCSHDRCMPLT, &one)) {
    perror("BPF");
    if (fd >= 0)
      close(fd);
    return -1;
  }
  return fd;
}
int inject(int fd, unsigned char *data) {
  int n = Moonbit_array_length(data);
  if (write(fd, data, n) == n)
    return 0;
  perror("write");
  return -1;
}
int drain(int fd, unsigned char *out) {
  unsigned char buf[4096] __attribute__((aligned(8)));
  int n = read(fd, buf, sizeof(buf));
  if (n < 0)
    return errno == EAGAIN ? 0 : -1;
  struct bpf_hdr *h = (void *)buf;
  if (n < (int)sizeof(*h) || h->bh_caplen != 42 || h->bh_hdrlen + 42 > n ||
      BPF_WORDALIGN(h->bh_hdrlen + 42) < (size_t)n)
    return -1;
  memcpy(out, buf + h->bh_hdrlen, 42);
  return 1;
}
int subnet(void) {
  const char *v = getenv("SUBNET");
  if (!v || (strcmp(v, "42") && strcmp(v, "43") && strcmp(v, "44")))
    exit(2);
  return atoi(v);
}

static const char *archive_path(void) {
  static char path[32];
  snprintf(path, sizeof path, "/run/leases-%d", subnet());
  return path;
}

int save(unsigned char *data) {
  int fd = open("/run/next", O_CREAT | O_TRUNC | O_WRONLY, 0600),
      n = Moonbit_array_length(data);
  if (fd < 0) {
    perror("archive");
    return -1;
  }
  int ok = write(fd, data, n) == n && fsync(fd) == 0;
  return close(fd) == 0 && ok ? rename("/run/next", archive_path()) : -1;
}
int load_archive(unsigned char *data) {
  int fd = open(archive_path(), O_RDONLY);
  if (fd < 0)
    return errno == ENOENT ? 0 : -1;
  int capacity = Moonbit_array_length(data);
  int n = read(fd, data, capacity);
  close(fd);
  return n > 0 && n < capacity ? n : -1;
}
// /run is a fresh tmpfs. The controller starts one DHCP worker at a time.
int boot_id(unsigned char *dst) {
  int fd = open("/run/boot", O_WRONLY | O_CREAT | O_EXCL, 0600);
  if (fd >= 0) {
    arc4random_buf(dst, 16);
    dst[6] = (dst[6] & 15) | 64;
    dst[8] = (dst[8] & 63) | 128;
    int n = write(fd, dst, 16);
    return close(fd) || n != 16 ? -1 : 0;
  }
  if (errno != EEXIST)
    return -1;
  fd = open("/run/boot", O_RDONLY);
  if (fd < 0)
    return -1;
  int n = read(fd, dst, 16);
  close(fd);
  return n == 16 ? 0 : -1;
}
