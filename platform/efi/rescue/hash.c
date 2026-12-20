// SPDX-License-Identifier: Apache-2.0
// Freestanding Mbed TLS platform hook, shared by boot and installation.
#include <stddef.h>
void mbedtls_platform_zeroize(void *p, size_t n) {
  volatile unsigned char *v = p;
  while (n--)
    *v++ = 0;
}
