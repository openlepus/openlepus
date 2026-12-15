// SPDX-License-Identifier: Apache-2.0
// Link only the U-Boot hash and its dependencies into an ARM64 Linux process.
#include <asm/hwcap.h>
#include <openssl/sha.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/auxv.h>
#include <time.h>

extern void sha256_csum_wd(const unsigned char *, unsigned int,
                           unsigned char *, unsigned int);

// U-Boot uses -mgeneral-regs-only. Its transform can clobber registers
// which Linux callers expect to be preserved across a function call.
__attribute__((noinline))
static void firmware_hash(const unsigned char *data, unsigned int size,
                          unsigned char *digest)
{
    sha256_csum_wd(data, size, digest, 64 * 1024);
    __asm__ volatile ("" ::: "v8", "v9", "v10", "v11", "v12", "v13", "v14", "v15");
}

static uint64_t now_ns(void)
{
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts))
        exit(1);
    return (uint64_t)ts.tv_sec * 1000000000 + ts.tv_nsec;
}

static int compare(const void *a, const void *b)
{
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return (x > y) - (x < y);
}

int main(void)
{
    // Synthetic buffers matching the two P0 payload sizes, without any disk.
    enum { kernel = 8354304, archive = 10865152, runs = 20 };
    static unsigned char data[kernel + archive];
    unsigned char expected[2][32], digest[2][32];
    uint64_t times[runs];
    const unsigned int edges[] = { 0, 1, 55, 56, 63, 64, 65, 127, 128, 129 };
    unsigned long caps = getauxval(AT_HWCAP);
    if (!(caps & HWCAP_CPUID) || !(caps & HWCAP_SHA2)) {
        fputs("This comparison needs ARM64 CPUID and SHA2\n", stderr);
        return 1;
    }
    uint64_t isar0;
    __asm__("mrs %0, id_aa64isar0_el1" : "=r" (isar0));
    unsigned int sha2 = (isar0 >> 12) & 0xf;
    if (sha2 != 1 && sha2 != 2) {
        fputs("The ARMv8 transform would not run on this CPU\n", stderr);
        return 1;
    }
    for (size_t i = 0; i < sizeof(data); i++)
        data[i] = (unsigned char)(i * 37 + (i >> 8));
    for (size_t i = 0; i < sizeof(edges) / sizeof(edges[0]); i++) {
        firmware_hash(data + 1, edges[i], digest[0]);
        if (!SHA256(data + 1, edges[i], expected[0]) ||
            memcmp(expected[0], digest[0], 32))
            return 1;
    }
    if (!SHA256(data, kernel, expected[0]) ||
        !SHA256(data + kernel, archive, expected[1]))
        return 1;
    for (int i = -1; i < runs; i++) {
        uint64_t start = now_ns();
        firmware_hash(data, kernel, digest[0]);
        firmware_hash(data + kernel, archive, digest[1]);
        uint64_t elapsed = now_ns() - start;
        if (memcmp(digest, expected, sizeof(digest)))
            return 1;
        if (i >= 0)
            times[i] = elapsed;
    }
    qsort(times, runs, sizeof(times[0]), compare);
    printf("%.3f | %.3f\n", times[9] / 1e6, times[18] / 1e6);
    return 0;
}
