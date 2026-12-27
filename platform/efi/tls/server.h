#pragma once
#include <stddef.h>

// One owner per session. The observer takes ownership on an SSE handoff.
struct tls_peer;
int tls_start(void);
struct tls_peer *tls_accept(void *pcb);
void tls_free(struct tls_peer *peer);
int tls_feed(struct tls_peer *peer, const unsigned char *data, size_t len);
int tls_read(struct tls_peer *peer, unsigned char *dest, size_t len);
int tls_write(struct tls_peer *peer, const unsigned char *data, size_t len);
void tls_shutdown(struct tls_peer *peer);
