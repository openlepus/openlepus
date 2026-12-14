// Freestanding Mbed TLS SHA-256 build. Keep internal checks fail-closed.
_Noreturn void moonbit_panic(void);
#define assert(x) ((x) ? (void)0 : moonbit_panic())
