// Single EFI network pump. All Mbed TLS callbacks stay in C.
#include "server.h"
#include <mbedtls/ctr_drbg.h>
#include <mbedtls/memory_buffer_alloc.h>
#include <mbedtls/platform.h>
#include <mbedtls/ssl.h>
#include <string.h>
#ifndef OPENLEPUS_RESCUE_FACTORY
#include "credentials.h"
#endif

extern int rescue_entropy(void *, unsigned char *, size_t);
extern int rescue_send(void *, const unsigned char *, size_t);
static unsigned char arena[512 * 1024];
static mbedtls_ssl_config config;
static mbedtls_x509_crt chain;
static mbedtls_pk_context key;
static mbedtls_ctr_drbg_context random_source;

struct tls_peer {
  mbedtls_ssl_context ssl;
  void *pcb;
  unsigned char wire[8192];
  size_t available;
};

#ifdef OPENLEPUS_RESCUE_FACTORY
#include "factory.h"
#endif

int tls_start(void) {
  mbedtls_memory_buffer_alloc_init(arena, sizeof(arena));
  mbedtls_ctr_drbg_init(&random_source);
  mbedtls_ssl_config_init(&config);
  mbedtls_x509_crt_init(&chain);
  mbedtls_pk_init(&key);
  if (mbedtls_ctr_drbg_seed(&random_source, rescue_entropy, NULL, NULL, 0) ||
#ifdef OPENLEPUS_RESCUE_FACTORY
      !cert_len || !key_len ||
      mbedtls_x509_crt_parse_der(&chain, cert_der, cert_len) ||
      mbedtls_pk_parse_key(&key, key_der, key_len, NULL, 0,
#else
      mbedtls_x509_crt_parse_der(&chain, cert_der, sizeof(cert_der)) ||
      mbedtls_pk_parse_key(&key, key_der, sizeof(key_der), NULL, 0,
#endif
                           mbedtls_ctr_drbg_random, &random_source) ||
      mbedtls_pk_check_pair(&chain.pk, &key, mbedtls_ctr_drbg_random, &random_source) ||
      mbedtls_ssl_config_defaults(&config, MBEDTLS_SSL_IS_SERVER,
                                  MBEDTLS_SSL_TRANSPORT_STREAM,
                                  MBEDTLS_SSL_PRESET_DEFAULT) ||
      mbedtls_ssl_conf_own_cert(&config, &chain, &key))
    return -1;
  mbedtls_ssl_conf_rng(&config, mbedtls_ctr_drbg_random, &random_source);
  return 0;
}

static int send_record(void *ctx, const unsigned char *buf, size_t len) {
  struct tls_peer *peer = ctx;
  return rescue_send(peer->pcb, buf, len);
}

static int recv_record(void *ctx, unsigned char *buf, size_t len) {
  struct tls_peer *peer = ctx;
  if (!peer->available)
    return MBEDTLS_ERR_SSL_WANT_READ;
  if (len > peer->available)
    len = peer->available;
  memcpy(buf, peer->wire, len);
  peer->available -= len;
  memmove(peer->wire, peer->wire + len, peer->available);
  return (int)len;
}

void tls_free(struct tls_peer *peer) {
  if (peer) {
    mbedtls_ssl_free(&peer->ssl);
    mbedtls_free(peer);
  }
}

struct tls_peer *tls_accept(void *pcb) {
  struct tls_peer *peer = mbedtls_calloc(1, sizeof(*peer));
  if (!peer)
    return NULL;
  peer->pcb = pcb;
  mbedtls_ssl_init(&peer->ssl);
  if (mbedtls_ssl_setup(&peer->ssl, &config)) {
    tls_free(peer);
    return NULL;
  }
  mbedtls_ssl_set_bio(&peer->ssl, peer, send_record, recv_record, NULL);
  return peer;
}

int tls_feed(struct tls_peer *peer, const unsigned char *data, size_t len) {
  if (len > sizeof(peer->wire) - peer->available)
    return -1;
  memcpy(peer->wire + peer->available, data, len);
  peer->available += len;
  return 0;
}

int tls_read(struct tls_peer *peer, unsigned char *dest, size_t len) {
  int n = mbedtls_ssl_read(&peer->ssl, dest, len);
  if (n == MBEDTLS_ERR_SSL_WANT_READ)
    return 0;
  return n > 0 ? n : -1;
}

int tls_write(struct tls_peer *peer, const unsigned char *data, size_t len) {
  return mbedtls_ssl_write(&peer->ssl, data, len) == (int)len ? 0 : -1;
}

void tls_shutdown(struct tls_peer *peer) {
  if (peer)
    mbedtls_ssl_close_notify(&peer->ssl);
}

// The EFI runtime has no hosted libc. X.509 text rendering is unavailable.
int snprintf(char *dst, size_t size, const char *format, ...) {
  if (size)
    dst[0] = 0;
  return -1;
}

int strcmp(const char *a, const char *b) { return strncmp(a, b, SIZE_MAX); }

char *strchr(const char *s, int value) {
  while (*s && *s != (char)value)
    s++;
  return *s == (char)value ? (char *)s : NULL;
}
