// Link-only stubs for the host GET smoke test.
int reserve_upload(unsigned char *code, int length) { return -1; }
int append_upload(unsigned char *data, int offset, int n) { return -1; }
void release_upload(void) {}
void restart_board(void) {}
int stage_copy(int offset, unsigned char *out, int size) { return -1; }
int stage_hash(int offset, int size, unsigned char *out) { return -1; }
int media_prepare(int mode) { return -1; }
int media_store(int part, int lba, int size) { return -1; }
int stream_prepare(int action, int slot, int prefix, int payload) { return -1; }
int stream_store(int offset, int size) { return -1; }
int stream_check(unsigned start, unsigned size, const unsigned char *hash) { return -1; }
