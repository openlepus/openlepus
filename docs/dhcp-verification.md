# DHCPv4 lease verification

The server promises at most one live binding at an IPv4 address in one scope.
A client may still use an old address after it moves. Keep that address
unavailable through its original deadline even if the pool changes back.

## What is proved

Run the [model proofs](development.md#protocol-proofs) with the pinned SDK.
The dashboard job checks the server rules, storage algorithms and verification
model on each pull request. Pushes to `main` add a second solver.

* [Server rules](../libs/model/service/dhcp/rules/server.mbt) are the functions the
  engine calls. They check the active generation, probe token, accepted clock
  range and reply publication conditions. They distinguish retransmission from
  xid reuse at T1 and preserve the larger of the requested and remaining lease.
  With a truncated clock, occupancy includes the deadline second. The [reply
  path](../libs/model/service/dhcp/delivery.mbt) still requires positive time left.
* [Lease transitions](../libs/model/service/dhcp/internal/state/) operate on
  the same occupancy values as the server. The [client invariant](#client-invariant)
  covers pairs of addresses, including the old and new address on a move.
  [Probe completion](../libs/model/service/dhcp/internal/state/offer.mbtp)
  requires the current generation, matching token and time strictly before
  expiry. After consumption, a non-checking row cannot complete again.
  Reusing an address and token together is a [separate case](#counterexamples).
* [Storage](../libs/model/service/dhcp/internal/table/storage.mbt) starts empty
  and grows on demand up to the configured limit of 1 to 4,096 slots. Growth
  copies every live row. [Unsigned search](../libs/model/service/dhcp/internal/table/slot.mbt)
  identifies every equal key at the same index or finds a strict insertion
  gap. A full table or a duplicate refuses insertion. Insertion moves the
  suffix by one and preserves strict order.
* Editing changes one row at its address or marks it with zero. Nonzero
  addresses stay strictly ordered. [Compaction](../libs/model/service/dhcp/internal/table/compact.mbt)
  preserves exactly the nonzero rows in order and clears the discarded tail.
  Pools, reservations and typed restore inputs exclude address zero.
* [Restore](../libs/model/service/dhcp/internal/table/restore.mbt) checks the
  combined input count by subtraction. The final scan accepts the entire
  staged array exactly when it fits and its addresses strictly increase.
  This rejects duplicates across leases, quarantines and holds. The
  [staging model](../libs/model/service/dhcp/verification/restore.mbtp)
  proves the remaining budget for each skipped or appended row. Starting
  with no clients, setting one membership bit records exactly the live
  identities seen so far. Rejecting a repeated identity preserves uniqueness.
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
The table projects to one map per store. A [slot](../libs/model/service/dhcp/internal/state/types.mbt)
has one state. The checker interns exact Client keys, using option 61 when
present and Ethernet address otherwise. An attached offer must belong to
the binding's client. The engine supplies receipt comparisons and reservation lookups.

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

## Client invariant

Fix a scope, two different addresses and an arbitrary client. At most one
address may contain an assigned lease for that client. A hold protects a
previous promise without identifying another binding. Checks and offers
do not count as bindings. If an offer is attached to a grant, both must
belong to the same client.

The [production types](../libs/model/service/dhcp/internal/state/types.mbt)
use the server's immutable `Lease` as the type parameter `L`. The proof
quantifies over any fixed function from that payload to a client identity.
The function used at runtime is `Lease::client`. No second store or
per-address verification data is needed.

| Induction case | Condition and result |
| --- | --- |
| [Base and frame](../libs/model/service/dhcp/internal/state/transfer.mbtp) | Empty slots have no owner. A successful restore starts from unique keys under the [storage assumptions](#storage-proof-boundary). Two non-target slots remain separate when each keeps the same lease payload or loses its binding. This includes unchanged slots. |
| [Advance, stop and withdrawal](../libs/model/service/dhcp/internal/state/sweep.mbt) | Filtering removes rows or keeps their complete lease. It can retain a pending offer after the grant expires, strip an expired offer or discard a receipt at retirement. Replacements in these passes have no attached offer. |
| [Attach and authorize](../libs/model/service/dhcp/internal/state/invariant.mbtp) | Attaching an offer for the slot's client preserves the holder. Selecting requires its xid and client. Renewing requires the existing holder. A new binding or renewal consumes any attached offer. |
| [Grant or move](../libs/model/service/dhcp/internal/state/transfer.mbt) | A renewal preserves the key. Before a new binding, each other assignment for that key becomes a hold through its old deadline. All other rows stay unchanged. The new binding is distinct from each resulting row. |
| [Duplicate requests](../libs/model/service/dhcp/internal/state/discover.mbt) and [removal](../libs/model/service/dhcp/internal/state/request.mbt) | A repeated discovery can reuse an offer or prior selecting receipt. A matching live offer takes priority over replay or silence on selection. Release removes only an assignment. Decline can also quarantine a pending offer. Neither creates a binding. |

These cases compose for sequences of the specified edits. They rely on the
caller to visit every other assignment before a new grant, project client
keys exactly, dispatch the selected edit once and report its changes in order.
The solver checks the generic slot functions and lemmas. It does not compile
the mutable `Store` and the entire `Engine::step` call graph into this proof.
The caller also supplies pool membership, MAC and reservation comparisons,
receipt matches, deadlines and guarded occupancy. A selector cannot use
an expired offer because the caller advances time before lookup.

The [clock bound](../libs/model/service/dhcp/internal/state/discover.mbtp)
leaves room for finite leases and the 2, 60 and 600 second deadlines. The
[deadline test](../libs/model/service/dhcp/engine_test.mbt) exercises a
longer offer selected at the original grant's deadline. With the guard
the engine renews the existing assignment. Without it the old lease expires
and the pending offer becomes a new binding. Both advertise the same duration.
The [mixed trace](../libs/model/service/dhcp/exploration_wbtest.mbt) checks
each changed cell against the edit relation, as well as deadlines, key
uniqueness and old handles under both clock policies. It includes invalid
inputs and no-op events.

A [whole-table checker](../libs/model/service/dhcp/verification/move.mbt)
also compares every projected address when a pending offer becomes a grant.
The [proof](../libs/model/service/dhcp/verification/move.mbtp) requires the
target to be the sole assignment for the client after acceptance. Every old
assignment for that key must become a hold with its original deadline. All
other projected cells must match exactly. Any two addresses that previously
had distinct owners retain client uniqueness. The projection omits raw names,
receipts and hardware details.

[Movement tests](../libs/model/service/dhcp/move_wbtest.mbt) exercise all
ordered pairs of distinct positions in an eight-slot store and selected
pairs in a full 4,096-slot store. They check the order of hold and grant
events, restart and expiry. Leaving the original assignment, shortening a
hold or losing another row must fail the comparison. This verifies the
checker for arbitrary inputs within its bounds. The mapping from actual
engine calls to the compared tables is tested on these traces.

## Storage proof boundary

The production functions operate on a fixed array with a live prefix. They
require the caller to maintain the bounds and ordering at entry. During
filtering, callbacks can edit the current row and record events. Search
resumes only after compaction. Indices expire on insertion or compaction.
For example, probe completion checks the token again after advancing time.

The pinned prover cannot refer to an old mutable array directly. A proof
can observe an arbitrary index and expected row for insertion or editing,
or an arbitrary row and its prior membership for compaction. Equality covers
the complete payload, including deadlines and tokens. Applying the result
to all rows in a normal call relies on the executable code ignoring those
optional arguments. Review this condition on changes. [Table tests](../libs/model/service/dhcp/internal/table/slot_test.mbt)
exercise both forms, all ten-slot deletion masks and high-bit keys.

The store checks scope, generation, restore permission, capacity and clock
before staging. Staging has no reference to the store. A rejection leaves
the table, clock and permission alone. After acceptance the single writer
publishes the batch without another fallible step. This argument relies on
the caller and on Core preserving the rows through append, sorting and array
conversion. The client proof models one arbitrary `Map.contains` result and
assumes exact client equality and ordinary map updates. [Store tests](../libs/model/service/dhcp/table_wbtest.mbt)
compare mutations with a separate map and check late rejection and retry.

Tests cover the mapping between transitions and the independent ownership
checker. The solver does not establish packet validity, machine arithmetic,
absence of revision wrap, atomic storage, boot identity or cancellation of
adapter work. [Generation exhaustion](../libs/model/service/dhcp/internal/state/authority.mbt)
rejects activation.
A 64-bit revision must not repeat while an old ticket can still be presented.
Keep [packet tests](../libs/model/service/dhcp/wire_test.mbt), [delivery tests](../libs/model/service/dhcp/delivery_test.mbt)
and [guest recovery](../tests/e2e/lease-recovery.test.mjs) for these boundaries.

## Publication and recovery

The Linux [worker](../apps/daemons/dhcpd/worker.mbt) serializes input, edits,
checkpoint and dispatch. The previous durable projection comes from a
successful [recovery](../apps/daemons/dhcpd/volume.mbt) or the last completed
checkpoint. A new iteration cannot read another input while awaiting storage.

| Event | Required result |
| --- | --- |
| Open a checkpoint | Both snapshots must belong to the worker. Any change to leases, holds or quarantines requires a save. With only count changes, update the report. With neither, reuse the durable state. |
| Save | Write and sync the stage, replace the primary and sync its directory before reporting. Offers and probes stay volatile. |
| Report | Atomically replace the observation in `/run`. Only success permits the next probe or reply. If reporting fails after the sync, the promise survives on disk. |
| Failure, cancellation or replacement | Discard the action. A blocked checkpoint cannot reopen on a late success. A stalled write grants no permission. The worker has no separate storage timeout. |
| Deliver | Recheck cancellation and the encoded reply against the owner, revision and sampled clocks. A changed duration permits one re-encode. An expired grant, another mismatch or a failed send ends this attempt. |
| Restart | Accept only the correct authority's archive and marker. Finish an interrupted first initialization only with an empty primary. A fresh volume can initialize. A damaged or missing initialized primary cannot fall back to an older copy. A read-only owner can report but cannot allocate. |

The [checkpoint proof](../libs/model/service/dhcp/rules/checkpoint.mbtp)
tracks successful save and report effects for one iteration. The initial
state requires neither effect to have happened. Each transition preserves
the condition that reaching `Ready` implies ownership and every required
effect. The send lemma combines this condition with the [last packet
decision](../libs/model/service/dhcp/rules/checkpoint.mbt). It relies on
[checkpoint](../apps/daemons/dhcpd/state.mbt) returning true only from
`Ready` and [delivery](../apps/daemons/dhcpd/delivery.mbt) running after it.

The worker obtains completions by awaiting its own operations. Exceptions
and cancellation return failure or unwind the worker. The model represents
these exits, timeout and a stale result explicitly. Identifying the correct
completion, truthful I/O results, exact snapshot comparison, the file lock
and actual crash durability remain adapter assumptions. A timeout input
models abandonment of the operation. It makes no liveness guarantee.
[Worker tests](../apps/daemons/dhcpd/worker_wbtest.mbt) cancel a grant on
both sides of a real checkpoint and count sends after archive and report
failures. [Volume tests](../apps/daemons/dhcpd/volume_wbtest.mbt) reopen a
renewal with a partial or synced stage, a visible rename or a synced
directory. They also cover a previous boot ID. Reopening a visible file
layout does not simulate power loss during a sync.

The [archive rules](../libs/model/service/dhcp/rules/archive.mbt) assume
exact comparisons of the scope tags and kernel boot IDs. LAN and radio
have different tags and limits. The [archive decoder](../apps/daemons/dhcpd/archive.mbt)
checks the bytes, checksum, identities, count, ranges and row lengths.
[Scope tests](../apps/daemons/dhcpd/authority_wbtest.mbt) copy a valid
archive between owners and check independent recovery.

* Store whole seconds left, at most 3,600 for a grant or hold and 600 for a
  quarantine. [Time lemmas](../libs/model/service/dhcp/rules/archive.mbtp)
  recover the exact same-boot deadline. Advance to the current sample after
  restore. At equality the guarded address remains occupied with zero seconds
  to advertise.
* On a different boot, start the saved remainder at zero. Elapsed uptime
  reduces it. The first writable recovery checkpoints the surviving rows
  against this boot. Later worker restarts keep those absolute deadlines.
  Time spent powered off is unknown.
* The wall-clock column is for display. [Legacy record parsing](../services/router/lease_table.mbt)
  and [damaged records](#counterexamples) are separate from the binary archive.
  [Rescue](../apps/rescue/server/dhcp.mbt) sends within the current call
  and starts empty on boot. It has no Linux checkpoint.

## Counterexamples

[Issue 305](https://github.com/openlepus/openlepus/issues/305) tracks the verification.
Each command below deliberately includes a skipped assertion that fails on
the current implementation. The ordinary control cases run in CI.

```sh
moon test libs/model/service/dhcp/rollover_wbtest.mbt --target llvm,wasm-gc --include-skipped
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
* [Token reuse](../libs/model/service/dhcp/rollover_wbtest.mbt). Finish A's
  probe inconclusively. Inject a revision of `UInt64::MAX - 1` and let three
  actual rejections cross zero. B checks the same address with the same xid.
  A repeated silent completion of A consumes B's check and returns an offer.
  No lease is granted. Without the counter jump the same traffic leaves B's
  check intact. This accelerates a counter boundary. It does not demonstrate
  a full cycle within two seconds on a device.
* [Retained ACK](../libs/model/service/dhcp/rollover_wbtest.mbt). Keep A's
  encoded ACK across release and a grant of that address to B. Jump to
  `UInt64::MAX - 1` and cross zero with five rejections. In the original
  second and generation, A's ticket and packet pass revalidation again.
  B is the only holder. Without the jump, both checks reject A. Neither
  production adapter retains the ticket across these grants. The test
  demonstrates a limit of the freshness check, without sending a stale ACK.
* [Record boundary](../services/router/snapshot_wbtest.mbt). The native
  writer emits single separators. Inserting an extra space can route a
  damaged row through legacy wall-clock handling in [admission](../services/router/lease_table.mbt).
  At the boot deadline with a past wall expiry the canonical row still
  protects the address, while the damaged one can admit a conflict.
  This case is outside the store's typed restore input.
