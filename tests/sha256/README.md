# U-Boot SHA-256 comparison

The [MoonBit driver](main.mbt) verifies the actual U-Boot hash against OpenSSL. It checks ten boundary sizes at an unaligned address, then hashes synthetic buffers of 8,354,304 and 10,865,152 bytes. Each run has one warm-up and twenty measured pairs. Digest comparisons, data generation and sorting happen outside the timed region. The output reports the tenth and nineteenth sorted samples in milliseconds.

The [native adapter](measure.c) checks ARM64 CPUID and SHA2 support, reads the monotonic clock and preserves Linux callee-saved SIMD registers around U-Boot's hash. Non-ARM64 hosts can run the formatting test, but cannot run the benchmark.

The [ARM64 workflow](../../.github/workflows/sha256.yml) runs compact, unrolled and ARMv8 implementations natively and under QEMU user mode. The x64 compiler emits one ARM64 LLVM object. Each variant is linked again on ARM64 against its own U-Boot object and the fixed SDK runtime. The pinned ARM64 SDK uses the same release as the x64 compiler. This avoids the ARM64 compiler's disabled LLVM backend.

For the host formatting test, run from the repository root with the pinned SDK, Clang, LLD and OpenSSL development files available.

```sh
mkdir -p .local
moon run tools/driver.mbtx --target llvm -- install "$PWD/.local/hash-clang"
MOON_CC="$PWD/.local/hash-clang" moon -C tests/sha256 test --deny-warn
```

The native entry initializes the MoonBit library before calling its exported benchmark. Keep the same driver and runtime revision when comparing measurements. These times include the MoonBit-to-native call boundary and cannot be treated as directly interchangeable with results from the earlier C driver.
