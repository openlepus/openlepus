# DHCPv4 lease verification

Within one scope, an address has at most one live binding. When a client moves, its previous address stays protected until the original deadline. Run the [model proofs](development.md#protocol-proofs) and keep the following boundaries in view.

## Client invariant

The [slot transitions](../libs/model/service/dhcp/internal/state/) preserve client uniqueness across two distinct addresses. An attached offer must match the assigned client. The [move proof](../libs/model/service/dhcp/verification/move.mbtp) checks that a grant leaves the new binding, holds previous addresses and preserves unrelated entries.

The caller must visit every previous assignment, project identities exactly, advance time, check pool membership and reservations, and apply the chosen edits once in order. The solver covers the specified transitions. [Ownership traces](../libs/model/service/dhcp/ownership_wbtest.mbt) and [movement tests](../libs/model/service/dhcp/move_wbtest.mbt) check correspondence with the mutable engine.

## Storage proof boundary

The [table contracts](../libs/model/service/dhcp/internal/table/) cover bounded edits, compaction and restore admission. They assume an ordered live prefix, valid bounds, exact key comparisons and ordinary Core collection behavior. Observing a row for proof must leave execution unchanged. A single writer validates the complete restore batch before publication.

[Table tests](../libs/model/service/dhcp/table_wbtest.mbt) compare actual edits with an independent map. [Packet](../libs/model/service/dhcp/wire_test.mbt) and [delivery](../libs/model/service/dhcp/delivery_test.mbt) tests cover real bytes and dispatch.

## Publication and recovery

The [checkpoint proof](../libs/model/service/dhcp/rules/checkpoint.mbtp) requires ownership, a successful save when needed and a successful report before delivery. Cancellation or failure blocks publication. Delivery depends on checking the current owner, revision, clocks and encoded reply after waiting.

The worker supplies accurate completion identities, effect results, file locking and snapshot comparisons. [Worker](../apps/daemons/dhcpd/worker_wbtest.mbt) and [volume](../apps/daemons/dhcpd/volume_wbtest.mbt) tests cover cancellation and interrupted checkpoints. Reopening a visible file layout cannot establish durability during power loss.

The [archive rules](../libs/model/service/dhcp/rules/archive.mbt) assume exact scope and boot IDs. Same-boot recovery preserves deadlines. After reboot, elapsed uptime reduces the saved remainder. Time without power is unknown. [Independent clients](../tests/e2e/host/lan/lease_recovery_test.mbt) check recovery on Linux. Rescue leases are volatile.

## Counterexamples

- [Rollover](../libs/model/service/dhcp/rollover_wbtest.mbt) checks that a stale probe or ACK cannot reuse a numeric token or revision after wraparound.
- [Record spacing](../services/router/snapshot_wbtest.mbt) checks that extra whitespace cannot switch a native lease to legacy wall-clock expiry during the last protected second.
- [Reservation replay](../libs/model/service/dhcp/reservation_replay_test.mbt) checks that another MAC cannot withdraw a reserved probe by reusing a client ID and transaction ID.
