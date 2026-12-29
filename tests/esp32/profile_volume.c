// Build a disposable guest volume. All input is synthetic test data.
#include "bd/lfs_rambd.h"
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
  if (argc != 3 || strlen(argv[2]) != 1)
    return 1;
  static unsigned char data[80 * 4096];
  lfs_rambd_t dev;
  const struct lfs_rambd_config ram = {.read_size = 128,
                                       .prog_size = 128,
                                       .erase_size = 4096,
                                       .erase_count = 80,
                                       .buffer = data};
  const struct lfs_config cfg = {.context = &dev,
                                 .read = lfs_rambd_read,
                                 .prog = lfs_rambd_prog,
                                 .erase = lfs_rambd_erase,
                                 .sync = lfs_rambd_sync,
                                 .read_size = 128,
                                 .prog_size = 128,
                                 .block_size = 4096,
                                 .block_count = 80,
                                 .block_cycles = -1,
                                 .cache_size = 512,
                                 .lookahead_size = 16};
  lfs_t fs;
  lfs_file_t file;
  // Tasmota 16.1.0 layout 5, active slot 0 or 1. The unused slot has
  // an invalid passphrase so accidental fallback is observable.
  unsigned char settings[4096] = {0};
  settings[3] = 16;
  settings[10] = 1;
  settings[11] = 16;
  settings[0xf36] = 5;
  settings[0xec8] = argv[2][0] == '1';
  const char *key =
      argv[2][0] == '2' ? "short"
      : argv[2][0] == '3'
          ? "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
          : "first-guest-key";
  const char *fields[] = {argv[2][0] == '4' ? "OpenLepus-Trial" : "first",
                          "second", settings[0xec8] ? "" : key,
                          settings[0xec8] ? "second-guest-key" : ""};
  size_t off = 0x17 + 4;
  for (int i = 0; i < 4; ++i) {
    size_t len = strlen(fields[i]) + 1;
    memcpy(settings + off, fields[i], len);
    off += len;
  }
  uint32_t crc = ~lfs_crc(0, settings, 4092);
  if (argv[2][0] == '5')
    crc ^= 1;
  for (int i = 0; i < 4; ++i)
    settings[4092 + i] = crc >> (8 * i);
  int size = sizeof settings;
  if (lfs_rambd_create(&cfg, &ram) || lfs_format(&fs, &cfg) ||
      lfs_mount(&fs, &cfg) ||
      lfs_file_open(&fs, &file, "/.settings", LFS_O_WRONLY | LFS_O_CREAT) ||
      lfs_file_write(&fs, &file, settings, size) != size ||
      lfs_file_close(&fs, &file) || lfs_unmount(&fs) || lfs_rambd_destroy(&cfg))
    return 1;
  FILE *out = fopen(argv[1], "wb");
  return !out || fwrite(data, 1, sizeof data, out) != sizeof data ||
         fclose(out);
}
