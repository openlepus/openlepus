// Build a disposable guest volume. All input is synthetic test data.
#include "bd/lfs_rambd.h"
#include <stdio.h>
#include <string.h>

int main(int argc, char **argv) {
  if (argc != 3)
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
  int size = strlen(argv[2]);
  if (lfs_rambd_create(&cfg, &ram) || lfs_format(&fs, &cfg) ||
      lfs_mount(&fs, &cfg) ||
      lfs_file_open(&fs, &file, "/openlepus.txt", LFS_O_WRONLY | LFS_O_CREAT) ||
      lfs_file_write(&fs, &file, argv[2], size) != size ||
      lfs_file_close(&fs, &file) || lfs_unmount(&fs) || lfs_rambd_destroy(&cfg))
    return 1;
  FILE *out = fopen(argv[1], "wb");
  return !out || fwrite(data, 1, sizeof data, out) != sizeof data ||
         fclose(out);
}
