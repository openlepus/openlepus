# OpenLepus development

Read the [overview](README.md), [architecture](docs/architecture.md) and [contribution guide](CONTRIBUTING.md) before editing. Use the [development guide](docs/development.md) for the toolchain and checks.

## Collaboration

- On resuming work, inspect the remote, branch, index, working tree and untracked files. Check `.local/README.md` for checkout-specific notes if present. Verify which changes are in `origin/main`, on the branch or still local.
- Keep goals, sequencing and proposals in the private [Roadmap](https://github.com/orgs/openlepus/projects/1). Start with [Now](https://github.com/orgs/openlepus/projects/1/views/4) for priorities. Check the relevant [Issue](https://github.com/openlepus/openlepus/issues), its blockers and acceptance criteria against the current code. Convert a matching draft in place when work starts.
- Fetch before starting new work and branch from the latest `origin/main`. Reuse the branch for the same task. Preserve unrelated changes and use a separate worktree when needed.
- Maintainers review progress at [milestones](CONTRIBUTING.md#milestone-reviews). For an assigned development goal, track the work in Issues, implement, verify, commit, push the feature branch and open a pull request without asking for approval at each step. Honor any narrower scope or explicit review checkpoint.
- Review the diff while checks run. Use separate worktrees for independent tasks within the assigned goal. Keep one owner responsible for review, failures and merging. Check outstanding runs at handoffs and resume points. Avoid continuous polling.
- Follow the [merge procedure](CONTRIBUTING.md#merging-a-reviewed-change). Queue the reviewed head for squash merge when the queue is enabled. Otherwise use squash auto-merge for eligible revisions. Do not refresh a branch solely because main advanced. Keep `main` free of direct commits and pushes. Report the PR, verification and remaining gaps, including any pending post-merge checks.
- Use English for project documentation and GitHub contributions. Keep the README available in English and Simplified Chinese. Reply to maintainers in their preferred language.
- Use a single [Conventional Commits title](CONTRIBUTING.md#sharing-a-change) for each commit, PR and squash result. Describe what changed. Put issue references, implementation context and verification in the PR body.
- Use ignored `.local/` for temporary work and private local resources. Remove spent logs and superseded drafts. Preserve reusable findings as a short, sanitized note in the relevant guide or issue. Never publish credentials, private network data or build artifacts.

## Design defaults

**One-way native calls.** MoonBit calls C. C must never call MoonBit except for necessary startup entry points and runtime initialization. This includes indirect calls through function pointers. Keep native callbacks in C and let MoonBit pull bounded events. Remove migrated Rescue symbols from the [CI inventory](tools/native-boundary.mbtx) in the same change.

Prioritize networking. Keep addressing, forwarding, reconciliation and rollback independent of any open page. Support management and recovery entirely through the local Web UI. Isolate lab fixtures.

Target new boards and fresh media. Verify first wired Web access offline, without a synchronized clock or prior installation. Use OpenLepus DHCPv4 and DNS on the device. Keep dnsmasq as an isolated reference. Test recovery of confirmed settings and the same service’s leases across restarts. No cross-provider lease migration is required.

Start with the operator's task. Before adding a service, setting or stored value, check whether the behavior can be omitted, derived or covered by an existing operation. Share a decision when callers agree on its meaning and failure cases. Review any change to published behavior separately, including remaining consumers, migration and rollback.

Treat the [UI as a projection of device state](docs/architecture.md#device-state-and-its-projections). Verify the device first with no subscriber, then check state delivery, reconnect and essential Web actions. Keep visual design and localization work separate from OS changes.

- **Full-stack MoonBit.** Share [typed models](libs/model/), messages and validation across native programs (LLVM) and Wasm-GC. Prefer exhaustive matches. Keep wire names in codecs and private fields server-side.
- **[Architecture boundaries](docs/architecture.md#architecture-boundaries).** Separate the operation, its entry points, runtime capabilities and image packaging. Let Web, CLI, optional Shell and automation call typed operations. Authenticate callers where required and enforce authorization on the device. Keep platform names, handles and I/O out of portable rules.
- **[Platform scope](docs/architecture.md#platform-scope).** Share semantics for the operations that overlap. Document each profile's supported subset, limits and intentional omissions. Test both supported behavior and unavailable operations. Preserve published contracts and distinguish a platform limit from unfinished integration.
- **[Design for verification](docs/architecture.md#decisions-and-evidence).** Name the state owner and invariants before changing a protocol, controller, supervisor, trial, recovery path or resource limit. Feed time, randomness, persistence results, completions, failures and cancellations into deterministic transitions. Keep a single decision a simple pure function. Avoid extra runtime machinery for proofs.
- **[MoonBit and native bindings](docs/architecture.md#moonbit-and-native-bindings).** Keep packet parsing, byte order conversion and policy in MoonBit. Avoid per-field FFI calls. Reuse a suitable library first. In platform adapters, prefer direct FFI for simple, verified ABIs and a thin `.c` wrapper for complex layouts, callbacks or immediate error capture. Document ownership and lifetimes. When optimizing a service, measure the operation separately from client throughput and latency.
- **[Sans-I/O network protocols](docs/architecture.md#network-protocol-cores).** Before writing protocol code, look first for a reusable MoonBit Sans-I/O implementation. Check its tests, license, dependencies, resource limits and behavior on every supported target. Keep protocol state and decisions in portable MoonBit. Pass in bytes, events and time. Return typed actions for adapters to execute. Test the core without real I/O or sleeps.
- **[Network daemons](docs/architecture.md#network-daemons).** Give each daemon a package and command under [apps/daemons](apps/daemons/). Keep one process per role and scope. Share Linux I/O helpers, keep each protocol's state private and check independent recovery with clients.
- **[Linux delivery](docs/service-management.md#current-images).** Build one multi-call ELF per device profile with hard links for enabled services and commands. Dispatch by `argv[0]` without a `lepus` prefix. Reject undeclared entries and check executable identity, parent, privileges and ownership separately. Keep PID 1 and pre-boot Rescue separate. Confine standalone daemon builds and legacy selectors to explicit test or migration profiles.
- **[Service targets and I/O](docs/architecture.md#service-targets).** Declare required capabilities and enabled operations per Linux, UEFI or U-Boot profile. Report unavailable capabilities separately from failed probes. Use MoonBit Async by default on Linux and the firmware pump before boot. Bound waits and queues and verify each enabled target with a client.
- **[Linux service management](docs/service-management.md).** Keep one writer of intent and one supervisor per role and subnet. Distinguish the supported images from the Plan D experiments. Check the executable map and child ownership independently.
- **[Reconciliation loops](docs/control-plane.md).** Identify who owns the desired state, observations and durable record for each resource. Use explicit monotonic time units for deadlines. [Cancel retired work](docs/architecture.md#io-ownership-and-cancellation) and reject stale revisions and instances. Preserve forwarding, trial deadlines, confirmation and rollback across management restarts.
- **[Publish–Subscribe and fine-grained reactivity](docs/reactivity.md).** Components subscribe to observed state through the shared feed. Reconnect from snapshots without replaying commands. Bound queues and history. Keep [connection, controller and service health](docs/control-plane.md#what-the-dashboard-can-verify) distinct.
- **[Presentation](docs/reactivity.md#compose-a-page).** Build views from authorized snapshots, events and typed results. Keep drafts, focus and selection local. Never let a view extend a deadline, authorize a write or replay a command on reconnect. Follow the [interface guidelines](docs/interface.md) when changing layout.
- **[Internationalization](docs/i18n.md#acceptance-criteria).** Keep language selection and formatting in presentation adapters. Use typed messages with public arguments. Design for offline resource bundles or equivalent generated tables. Test resource selection, fallback and representative usage. Avoid repeating device scenarios per language or asserting every translated field.
- **[In-process integration](docs/architecture.md#service-integration).** Prefer embedded library APIs over CLIs or generated configuration. Preserve privilege and fault isolation.

Reuse metric definitions, including units, sampling windows and missing-data semantics. [Choose tools by task](docs/development.md#choosing-a-build-tool).

## Verification

- Use `moon prove` routinely on critical production decisions. Specify outcomes and bounds. For stateful rules, prove initialization and preservation across legal events incrementally. Update the [verification inventory](docs/development.md#verification-inventory) with the exact scope, assumptions and remaining tests. Never weaken a contract to get a passing proof.
- Run [the shared model proofs](docs/development.md#protocol-proofs) with `(cd libs/model && MOON_WORK=off moon prove --deny-warn)` and Z3 on `PATH`. The required CI dashboard job runs every proof-enabled package in this module. Extend CI when adding proofs outside it.
- [Refactor tests](docs/testing.md#refactoring-tests) with their owners. Merge duplicates, split unrelated failures and rewrite implementation-dependent checks around observable contracts. Before removing a case, identify the surviving proof or test for each distinct assertion and reproduce the regression. Preserve independent clients, boundary cases and platform-specific refusals.
- Exercise adapters with independent clients. Verify restarts and recovery in isolated ARM64 guests and check hardware-specific behavior on the target board. Report proof, host, guest and hardware results separately.

Run focused checks locally, then push the branch and use [GitHub Actions](docs/development.md#local-feedback-and-github-actions) for integration and regression coverage. Inspect generated interfaces. Count passing checks on the latest revision toward verification, including LLVM, Wasm-GC, Chrome and ARM64 guests. Repeat a suite locally when investigating a failure or filling a coverage gap.

Use only isolated lab networks, loopback port forwarding and disposable virtual media. Never change the host's network configuration.

Check local links and whitespace in new and existing documentation. Test commands before documenting them. Report the checks performed and any remaining gaps, distinguishing host execution, emulation and hardware.
