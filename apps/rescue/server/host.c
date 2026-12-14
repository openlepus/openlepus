// Host smoke test: one HTTP request over stdio with no system disk.
#include <stdio.h>
int media_open(void) { return 0; }
void media_close(void) {}
int media_sector(int lba, unsigned char *dst) { return -1; }
int media_is_blank(void) { return -1; }
int listen_port(int port) { return 0; }
int take_peer(void) {
  static int calls;
  return calls++ ? -1 : 0;
}
int peer_capacity(void) { return 1; }
int receive_capacity(void) { return 8192; }
int receive_chunk(unsigned char *buf, int capacity) {
  return fread(buf, 1, capacity, stdin);
}
void emit_bytes(unsigned char *data, int n) { fwrite(data, 1, n, stdout); }
int transmit(void) { return fflush(stdout); }
void release_peer(void) {}
void publish_event(const unsigned char *data, int count) {}
int observe_events(unsigned char *header, int count) { return -1; }
