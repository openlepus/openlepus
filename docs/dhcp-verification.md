# DHCPv4 lease verification

The server promises at most one live binding at an IPv4 address in one scope.
A client may still use an old address after it moves. Keep that address
unavailable through its original deadline even if the pool changes back.

## What is proved

Run the [model proofs](development.md#protocol-proofs) with the pinned SDK.
The dashboard job checks both packages on each pull request.

* [Server rules](../libs/model/service/dhcp/rules/server.mbt) are the functions the
  engine calls. They check the active generation, probe token, accepted clock
  range and reply publication conditions. They distinguish retransmission from
  xid reuse at T1 and preserve the larger of the requested and remaining lease.
  With a truncated clock, occupancy includes the deadline second. The [reply
  path](../libs/model/service/dhcp/delivery.mbt) still requires positive time left.
* [Table lemmas](../libs/model/service/dhcp/verification/table.mbtp) start with
  an empty, strictly increasing sequence of immutable slot addresses and a
  capacity of 1 to 4,096. Insertion into a strict gap with room, stable removal
  and in-place state updates preserve order and capacity. A sorted, bounded
  restore with no equal neighbours also satisfies the invariant. Equal keys
  therefore identify the same slot.
* [Ownership](../libs/model/service/dhcp/verification/ownership.mbtp) specifies
  the postconditions of an [edit checker](../libs/model/service/dhcp/verification/ownership.mbt).
  [Map lemmas](../libs/model/service/dhcp/verification/bindings.mbtp) use
  [mizchi/veri's Why3 finite maps](https://github.com/mizchi/veri/tree/f56120c503a1cc84fd9bc32a6cc52c63e30876ee/fmap).
  An absent key reads as free. Updating one key preserves every other binding.
  At the edited key a live grant keeps its owner and at least its deadline,
  becomes a hold, or ends by that client's release or decline. A live hold
  or quarantine cannot change. These properties compose over any sequence
  of accepted edits and unchanged rows.

## Correspondence with the server

Each [Store](../libs/model/service/dhcp/store.mbt) has a single writer.
The table projects to one map per store. A [slot](../libs/model/service/dhcp/lease.mbt)
has one state. The checker interns exact Client keys, using option 61 when
present and Ethernet address otherwise. An attached offer must belong to
the binding's client. Receipt and transaction checks remain in the engine.

| Event | Effect to check |
| --- | --- |
| [Discover or select](../libs/model/service/dhcp/allocation.mbt) | A free address becomes a check or a direct offer. A repeated discovery cannot collect an unchecked offer. Another server's selection may withdraw a matching transaction. |
| [Probe completion](../libs/model/service/dhcp/conflict.mbt) | Match generation, address, checking state and token. At two seconds the check expires. Silence can produce an offer, a failure withdraws, and an occupied address enters quarantine for 600 seconds. A retry is a separate edit of a free address. |
| Grant or renew | Match the client's pending offer or existing binding. Replaying a lost ACK preserves expiry. A move changes the previous binding to a hold before assigning the new address. |
| [Release, decline, time, stop or replace](../libs/model/service/dhcp/engine.mbt) | Release frees a binding. Decline quarantines. Advance time before dispatch. An expired binding may leave a still-live offer. Retirement discards checks, offers and receipts. Replacement claims a fresh generation. |
| Checkpoint and restart | The [Linux worker](../apps/daemons/dhcpd/worker.mbt) checkpoints before sending. Recheck generation, revision and clocks after a wait. Restore a validated [archive](../apps/daemons/dhcpd/archive.mbt) once on the same boot. Rescue starts empty. |

The [trace test](../libs/model/service/dhcp/ownership_wbtest.mbt) checks actual
rows before and after each event, including two-client completion orders,
duplicate callbacks, both clock policies, pool migration and restore.
The checker never chooses an address or sends a reply. The [import test](../tests/e2e/model-imports.test.mjs)
keeps the checker and its proof library out of production. No extra table,
per-lease field or runtime scan is needed.

The proofs assume the search gap, sorting, insertion and retention semantics
of the array operations. The compiler does not prove that every mutation of
the real store implements these edits. The trace tests check that correspondence
on concrete runs. They also check unique client bindings, a separate property
from one binding per address. The solver does not establish packet validity,
machine arithmetic, absence of revision wrap, atomic storage, boot identity
or cancellation of adapter work. Generation exhaustion rejects activation.
A 64-bit revision must not repeat while an old ticket can still be presented.
Keep [packet tests](../libs/model/service/dhcp/wire_test.mbt), [delivery tests](../libs/model/service/dhcp/delivery_test.mbt)
and [guest recovery](../tests/e2e/lease-recovery.test.mjs) for these boundaries.

## Counterexamples

[Issue 305](https://github.com/openlepus/openlepus/issues/305) tracks the verification.
Each command below deliberately includes a skipped assertion that fails on
the current implementation. The ordinary control cases run in CI.

```sh
moon test libs/model/service/dhcp/reservation_replay_test.mbt --target llvm,wasm-gc --include-skipped
moon test services/router/snapshot_wbtest.mbt --target llvm --deny-warn --include-skipped
```

* [Reserved probe](../libs/model/service/dhcp/reservation_replay_test.mbt).
  A different MAC with the same client identifier and xid can withdraw a
  reserved address check by selecting another server. The same request
  after the offer is ignored. The [hardware gate](../libs/model/service/dhcp/reservation.mbt)
  checks pending and assigned rows but omits checks in flight. Client
  equality alone cannot establish reservation authority. The replay
  demonstrates a lost check, without a second grant.
* [Record boundary](../services/router/snapshot_wbtest.mbt). The native
  writer emits single separators. Inserting an extra space can route a
  damaged row through legacy wall-clock handling in [admission](../services/router/lease_table.mbt).
  At the boot deadline with a past wall expiry the canonical row still
  protects the address, while the damaged one can admit a conflict.
  This case is outside the store's typed restore input.
