// Link-only stubs. All media acceptance runs inside the test EFI application.
int fixture_size(void) { return 0; }
int fixture_action(void) { return 0; }
void fixture_report(int result) {}
int media_open(void) { return -1; }
void media_close(void) {}
int media_sector(int lba, unsigned char *out) { return -1; }
int stage_copy(int offset, unsigned char *out, int size) { return -1; }
int stage_hash(int offset, int size, unsigned char *out) { return -1; }
int media_prepare(int retry) { return -1; }
int media_store(int part, int lba, int size) { return -1; }
