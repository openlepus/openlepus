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

## Documentation

- Write for the reader’s task. Describe what works, who owns it, supported limits and observable outcomes. Keep implementation details in code and explain non-obvious decisions in nearby comments.
- Give each topic one home. Keep the README short, explain shared responsibilities in [architecture](docs/architecture.md), list target coverage in [platforms](docs/platforms.md) and put essential operating steps in [first use](docs/getting-started.md). Link to the owner instead of copying tables or procedures.
- Show application services once above the portable models and Sans-I/O protocols. Show platform adapters as the providers of I/O. Keep UEFI and U-Boot Web Rescue separate from normal startup. Distinguish reusable code, enabled operations, experimental ports and verified release targets.
- Update both READMEs, first-use guides and architecture SVGs together when their content changes. Keep English and Simplified Chinese equivalent. Render both diagrams and check labels, accessibility text and links.
- Prefer a short edit to an existing guide. Keep specialist checks near their tests, plans in the Roadmap and research, measurements and review history in Issues or PRs. Remove obsolete text and repair references in the same change.
- Preserve essential setup, trust, data-loss and recovery instructions, licensing, published contracts and verification limits. Check claims against the current code and release evidence. Keep host, emulation and hardware results distinct.

## Design defaults

**One-way native calls.** MoonBit calls C. C must never call MoonBit except for necessary startup entry points and runtime initialization. This includes indirect calls through function pointers. Keep native callbacks in C and let MoonBit pull bounded events. Keep the [CI inventory](tools/check/native-boundary.mbtx) limited to bootstrap symbols.

Prioritize networking. Keep addressing, forwarding, reconciliation and rollback independent of any open page. Support management and recovery entirely through the local Web UI. Isolate lab fixtures.

Target new boards and fresh media. Verify first wired Web access offline, without a synchronized clock or prior installation. Use OpenLepus DHCPv4 and DNS on the device. Keep dnsmasq as an isolated reference. Test recovery of confirmed settings and the same service’s leases across restarts. No cross-provider lease migration is required.

Start with the operator's task. Before adding a service, setting or stored value, check whether the behavior can be omitted, derived or covered by an existing operation. Review any change to published behavior separately, including remaining consumers, migration and rollback.

**Change locality.** Identify the rule that changes and the module that owns it. If several callers must change together, check for a decision they repeat or a domain concept the current model cannot express. Reuse or extend the owner when callers agree on meaning and failure cases. Keep distinct lifetimes, authority checks and platform constraints explicit.

Review the diff by asking where the next change to that rule would land. For example, changing a watchdog threshold should leave process launch arguments and browser contracts alone. Keep unrelated fixes in separate PRs. Preserve independent tests, proofs, generated interfaces and required documentation regardless of file count.

Treat the [UI as a projection of device state](docs/architecture.md#presentation). Verify the device first with no subscriber, then check state delivery, reconnect and essential Web actions. Keep visual design and localization work separate from OS changes.

- **Full-stack MoonBit.** Share [typed models](libs/model/), messages and validation across Native programs (C backend) and MoonBit JS. Write browser logic in MoonBit and compile it to JS. Reuse browser bindings for platform APIs. Avoid handwritten JS, including inline snippets. Prefer exhaustive matches. Keep wire names in codecs and private fields server-side.
- **[Architecture boundaries](docs/architecture.md).** Separate the operation, its entry points, runtime capabilities and image packaging. Let Web, CLI, optional Shell and automation call typed operations. Authenticate callers where required and enforce authorization on the device. Keep platform names, handles and I/O out of portable rules.
- **[Platform scope](docs/platforms.md).** Share semantics for the operations that overlap. Document each profile's supported subset, limits and intentional omissions. Test both supported behavior and unavailable operations. Preserve published contracts and distinguish a platform limit from unfinished integration.
- **[Design for verification](#verification).** Name the state owner and invariants before changing a protocol, controller, supervisor, trial, recovery path or resource limit. Feed time, randomness, persistence results, completions, failures and cancellations into deterministic transitions. Keep a single decision a simple pure function. Avoid extra runtime machinery for proofs.
- **[MoonBit and native bindings](docs/architecture.md#platform-adapters).** Keep packet parsing, byte order conversion and policy in MoonBit. Avoid per-field FFI calls. Reuse a suitable library first. In platform adapters, prefer direct FFI for simple, verified ABIs and a thin `.c` wrapper for complex layouts, callbacks or immediate error capture. Document ownership and lifetimes. When optimizing a service, measure the operation separately from client throughput and latency.
- **[Sans-I/O network protocols](docs/architecture.md#sans-io-networking).** Before writing protocol code, look first for a reusable MoonBit Sans-I/O implementation. Check its tests, license, dependencies, resource limits and behavior on every supported target. Keep protocol state and decisions in portable MoonBit. Pass in bytes, events and time. Return typed actions for adapters to execute. Test the core without real I/O or sleeps.
- **[Network daemons](docs/architecture.md#application-services).** Give each daemon a package and command under [apps/daemons](apps/daemons/). Keep one process per role and scope. Share Linux I/O helpers, keep each protocol's state private and check independent recovery with clients.
- **[Linux delivery and supervision](docs/architecture.md#linux-processes).** Build one multi-call ELF per device profile with hard links for enabled services and commands. Dispatch by `argv[0]` without a `lepus` prefix. Reject undeclared entries and check executable identity, parent, privileges and ownership separately. Keep PID 1 and pre-boot Rescue separate. Confine standalone daemon builds and legacy selectors to explicit test or migration profiles. Keep one writer of intent and one supervisor per role and subnet. Check the executable map and child ownership independently.
- **[Service targets and I/O](docs/platforms.md).** Declare required capabilities and enabled operations for each target profile. Report unavailable capabilities separately from failed probes. Use MoonBit Async by default on Linux and the firmware pump before boot. Bound waits and queues and verify each enabled target with a client.
- **[Reconciliation loops](docs/architecture.md#device-state-and-recovery).** Identify who owns the desired state, observations and durable record for each resource. Use explicit monotonic time units for deadlines. Cancel retired work and reject stale revisions and instances. Preserve forwarding, trial deadlines, confirmation and rollback across management restarts.
- **[Publish–Subscribe and fine-grained reactivity](docs/architecture.md#presentation).** Components subscribe to observed state through the shared feed. Reconnect from snapshots without replaying commands. Bound queues and history. Keep connection, controller and service health distinct.
- **[Presentation](docs/architecture.md#presentation).** Build views from authorized snapshots, events and typed results. Keep drafts, focus and selection local. Never let a view extend a deadline, authorize a write or replay a command on reconnect. Follow the [interface guidelines](docs/interface.md) when changing layout.
- **[Internationalization](docs/i18n.md#acceptance-criteria).** Keep language selection and formatting in presentation adapters. Use typed messages with public arguments. Design for offline resource bundles or equivalent generated tables. Test resource selection, fallback and representative usage. Avoid repeating device scenarios per language or asserting every translated field.
- **[In-process integration](docs/architecture.md#application-services).** Prefer embedded library APIs over CLIs or generated configuration. Preserve privilege and fault isolation.

Reuse metric definitions, including units, sampling windows and missing-data semantics. [Choose tools by task](docs/development.md#choosing-a-build-tool).

## Verification

- Use `moon prove` routinely on critical production decisions. Specify outcomes and bounds. For stateful rules, prove initialization and preservation across legal events incrementally. Update the [verification inventory](docs/development.md#verification-inventory) with the exact scope, assumptions and remaining tests. Never weaken a contract to get a passing proof.
- Run [the shared model proofs](docs/development.md#protocol-proofs) with `(cd libs/model && MOON_WORK=off moon prove --deny-warn)` and Z3 on `PATH`. The required CI dashboard job runs every proof-enabled package in this module. Extend CI when adding proofs outside it.
- Test behavior OpenLepus owns. Name the user-visible failure or integration mistake the test would catch and what we would fix. Leave a dependency’s own guarantees to its upstream suite. Exercise our configuration, use of its API, error handling and cleanup where they can fail.
- Before adding a test, check which proof, unit test or end-to-end scenario would already fail for the same defect. Extend that coverage when the inputs and failure are equivalent. Keep another layer when it catches a different defect or provides an independent observation.
- [Refactor tests](docs/testing.md#refactoring-tests) with their owners. Merge duplicates, split unrelated failures and rewrite implementation-dependent checks around observable contracts. Drop unit tests for removed features, including checks that only assert their absence. For behavior that remains supported, identify the surviving proof or test and reproduce the regression before removing a case. Preserve independent clients, boundary cases and platform-specific refusals.
- Exercise adapters with independent clients. Verify restarts and recovery in isolated ARM64 guests and check hardware-specific behavior on the target board. Report proof, host, guest and hardware results separately.

Run focused checks locally, then push the branch and use [GitHub Actions](docs/development.md#local-feedback-and-github-actions) for integration and regression coverage. Inspect generated interfaces. Count passing checks on the latest revision toward verification, including MoonBit Native, MoonBit JS, Chrome and ARM64 guests. Repeat a suite locally when investigating a failure or filling a coverage gap.

Keep virtual labs isolated. Use loopback port forwarding and disposable virtual media. For a [physical BPI-R3 smoke test](docs/bpi-r3-hardware.md#connected-ram-smoke-test), keep the management LAN private. WAN may stay connected to a trusted uplink. Never change the host's network configuration.

Check local links and whitespace in new and existing documentation. Test commands before documenting them. Report the checks performed and any remaining gaps, distinguishing host execution, emulation and hardware.
