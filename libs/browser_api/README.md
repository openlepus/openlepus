# OpenLepus browser API

This package is the typed Wasm-GC boundary for browser capabilities used by the
Dashboard and pre-boot Rescue clients. It deliberately exposes project-level
operations rather than raw DOM objects so workflow state remains in MoonBit.

The host implementation owns only browser adaptation and resource lifetime.
`Resource` and `Scope` release callbacks before cancelling DOM listeners,
requests, timers, uploads or event streams. Callers can therefore replace a
workflow without allowing a queued browser event to call an old Wasm closure.

Keep new browser capabilities behind this package. The public API should stay
portable enough for native tests and narrow enough that the Wasm-GC host asset
can remain trimmed for Rescue's 16,000-byte resource limit.
