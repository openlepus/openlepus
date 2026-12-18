// SPDX-License-Identifier: Apache-2.0
// Native ABI boundary. The benchmark and all comparisons live in MoonBit.
#include <openssl/sha.h>
#include <stdint.h>
#include <stdlib.h>
#include <time.h>
#ifdef __aarch64__
#include <asm/hwcap.h>
#include <sys/auxv.h>
extern void sha256_csum_wd(const unsigned char *, unsigned int,
                           unsigned char *, unsigned int);
#endif

int hash_cpu_supported(void) {
#ifdef __aarch64__
    unsigned long caps = getauxval(AT_HWCAP);
    if (!(caps & HWCAP_CPUID) || !(caps & HWCAP_SHA2)) return 0;
    uint64_t isar0;
    __asm__("mrs %0, id_aa64isar0_el1" : "=r" (isar0));
    unsigned int sha2 = (isar0 >> 12) & 0xf;
    return sha2 == 1 || sha2 == 2;
#else
    return 0;
#endif
}

// U-Boot's -mgeneral-regs-only transform may clobber Linux callee-saved SIMD.
__attribute__((noinline))
void hash_firmware(const unsigned char *data, int offset, int size,
                   unsigned char *digest) {
#ifdef __aarch64__
    sha256_csum_wd(data + offset, size, digest, 64 * 1024);
    __asm__ volatile ("" ::: "v8", "v9", "v10", "v11", "v12", "v13", "v14", "v15");
#else
    (void)data; (void)offset; (void)size; (void)digest;
    abort();
#endif
}

void *hash_reference(const unsigned char *data, int offset, int size,
                     unsigned char *digest) {
    return SHA256(data + offset, size, digest);
}

uint64_t hash_now_ns(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts)) abort();
    return (uint64_t)ts.tv_sec * 1000000000 + ts.tv_nsec;
}

#ifdef OPENLEPUS_HASH_MAIN
// The generated library entry initializes MoonBit before the exported driver.
extern int hash_init(int, char **);
extern int hash_measure(void);
int main(int argc, char **argv) {
    if (hash_init(argc, argv)) return 1;
    hash_measure();
    return 0;
}
#endif
