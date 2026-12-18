# U-Boot SHA-256 comparison

The [MoonBit driver](main.mbt) verifies the actual U-Boot hash against OpenSSL. It checks ten boundary sizes at an unaligned address, then hashes synthetic buffers of 8,354,304 and 10,865,152 bytes. Each run has one warm-up and twenty measured pairs. Digest comparisons, data generation and sorting happen outside the timed region. The output reports the tenth and nineteenth sorted samples in milliseconds.

The [native adapter](measure.c) checks ARM64 CPUID and SHA2 support, reads the monotonic clock and preserves Linux callee-saved SIMD registers around U-Boot's hash. Non-ARM64 hosts can run the formatting test, but cannot run the benchmark.

The [ARM64 workflow](../../.github/workflows/sha256.yml) runs compact, unrolled and ARMv8 implementations natively and under QEMU user mode. Each variant gets a separate build directory so Moon cannot reuse an executable linked to another hash object. The pinned ARM64 SDK uses the same release as the x64 SDK.

For the host formatting test, run from the repository root with the pinned SDK, Clang, LLD and OpenSSL development files available.

```sh
mkdir -p .local
moon run tools/driver.mbtx --target llvm -- install "$PWD/.local/hash-clang"
MOON_CC="$PWD/.local/hash-clang" moon -C tests/sha256 test --deny-warn
```

The workflow additionally sets `OPENLEPUS_HASH_OBJECT` to the isolated U-Boot object when linking on ARM64. Keep the same driver and runtime revision when comparing measurements. These times include the MoonBit-to-native call boundary and cannot be treated as directly interchangeable with results from the earlier C driver.
