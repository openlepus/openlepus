# OpenLepus development

Read the [overview](README.md), [architecture](docs/architecture.md) and [contribution guide](CONTRIBUTING.md) before editing. Use the [development guide](docs/development.md) for the toolchain and checks.

## Collaboration

- Inspect the remote, branch, staging area and working tree before editing. Preserve unrelated work. An empty remote may have no main branch yet.
- For new work, start from updated `origin/main` when it exists. Reuse the current branch for the same task. When an issue exists, check its current scope and acceptance criteria.
- Use English for project documentation and GitHub contributions. Keep the README available in English and Simplified Chinese. Reply to maintainers in their preferred language.
- Write one English Conventional Commits title about what changed. Omit implementation notes, issue links and milestone labels. Commit, push or publish only when authorized.
- Keep internal discussions, proposals and plans in the ignored `.local/` directory. Never publish local drafts, credentials, private network data or build artifacts.

## Implementation

- Keep services importable with typed configuration, lifecycle, snapshots and events. Choose process boundaries by permissions and failure impact. Network services must survive management restarts.
- Share public validation, messages and state definitions across targets. Private fields stay on the server. Keep trial, confirmation and rollback behavior consistent.
- Reuse the existing subscription feed and metric definitions. Specify units, sampling windows, missing readings and reconnect behavior. Bound queues and local history.
- Evaluate package reuse before adding a protocol implementation. Check dependencies, licenses, supported targets and resource costs. Keep platform adapters small and document their boundaries.
- Keep user-facing copy focused on the product and the action. Reuse the local interface components and bilingual messages wherever the target permits.

## Verification

Run formatting, checks and relevant tests. Verify shared code on Native and Wasm-GC and inspect generated interfaces. Check browser behavior in Chrome. Use only isolated lab networks, loopback port forwarding and disposable virtual media. Never change the host's network configuration.

Check local links and whitespace in new and existing documentation. Test commands before documenting them. Report the checks performed and any remaining gaps, distinguishing host execution, emulation and hardware.
