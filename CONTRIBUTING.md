# Contributing to OpenLepus

Start with the [design defaults](AGENTS.md#design-defaults), [architecture](docs/architecture.md) and [development guide](docs/development.md). Keep the dashboard usable without internet access and preserve local recovery when a network change fails.

## Working on a change

- Maintainers track priorities in the private [Roadmap](https://github.com/orgs/openlepus/projects/1). Use [GitHub Issues](https://github.com/openlepus/openlepus/issues) for concrete changes. Reuse an existing issue or convert its project draft in place. State the expected outcome, acceptance criteria and dependencies.
- Check the current branch and working tree before starting. Compare the issue's acceptance criteria with the implementation and tests already present. A change can be in progress while another issue still blocks final verification.
- Fetch `origin/main` and create a feature branch for each change, for example `fix/lease-display`. Continue related work on that branch. Integrate changes into `main` through pull requests.
- Keep shared data formats and validation in [the model](libs/model/). Isolate Linux, firmware and browser dependencies in their respective components. Keep the network controller independent of dashboard restarts.
- Follow the [Web interface guidelines](docs/interface.md) and [i18n and l10n acceptance criteria](docs/i18n.md#acceptance-criteria) for dashboard and Rescue changes. Keep released catalogues complete. Test representative message use and fallback when presentation changes. Check narrow screens and both themes for layout changes and reconnection for live updates.
- Start with [focused local checks](docs/development.md#local-feedback-and-github-actions) and review generated package interfaces. Open the pull request early so GitHub Actions can run the shared suites during review. Use the latest results for [guest](docs/testing.md) and [firmware](docs/firmware.md) verification. Cover missing cases directly.
- Use synthetic addresses and isolated guests. Keep temporary notes in `.local/`. Remove debugging logs when the investigation ends. Record useful findings and reproduction steps in the relevant issue or guide. Exclude credentials, personal network data, machine-specific paths, disk images and generated firmware from commits and uploads.

## Milestone reviews

Maintainers can review a group of completed changes together. Once a maintainer assigns a development goal, carry the agreed work through issue tracking, implementation, verification and pull request delivery. Share progress at meaningful milestones so the maintainer can inspect the evidence or redirect the work. A request for planning only or for review before a particular step takes precedence.

If the scope changes or a decision needs maintainer input, explain the specific question and continue independent work. Releases and deployments require a separate decision.

## Merging a reviewed change

Review the complete diff against the issue and verify the head commit and current base. Resolve feedback and complete any requested reviews or agreed checkpoints before enabling a merge.

Keep the reviewed head when `main` advances. Update the branch for conflicts or dependencies and review the resulting diff again. Resolve review conversations and verify the head SHA before requesting a merge.

With the merge queue enabled, add the reviewed revision to the queue. GitHub tests it with the latest base and the changes ahead of it, then squashes passing changes in order. While [required checks](docs/development.md#local-feedback-and-github-actions) run on a sole-owner branch, enable auto-merge to enter the queue when eligible. Without a queue, choose **Squash and merge** for auto-merge. On shared branches, wait for checks and verify the reviewed head with the other writers before queuing or merging manually.

Before pushing changes, remove any queue entry and disable auto-merge. Review the new revision before submitting it again. If GitHub removes a change from the queue, inspect the merge group checks and any conflicts before rejoining.

If a check fails, investigate the failed attempt before retrying. Confirm the merged commit on `main` and report any [outstanding runs](docs/development.md#following-checks) separately.

## Sharing a change

Use English for issues, pull requests, technical documentation and commits. Maintain the first-use guide and architecture diagram in English and Simplified Chinese. Follow the [documentation guidelines](AGENTS.md#documentation). Keep both [English](README.md) and [Simplified Chinese](README_zh_CN.md) introductions aligned.

In Chinese text and diagrams, prefer established Chinese terms. When a technical term has no widely accepted translation, keep the English term, such as *multi-call binary*, and explain its meaning in plain Chinese on first use where helpful.

Use one Conventional Commits title for each commit and pull request. Describe what changes for the reader, for example `fix(dashboard): restore live readings after reconnecting`. For documentation and tooling, name the improvement directly.

Link the issue in the PR body. Summarize the outcome, relevant design decisions and verification. For partial work, say which criteria remain open and avoid automatic issue closure. For interface changes, list the locales tested and any gaps. Distinguish host checks, virtual guests and physical devices. Include only reproducible observations and sanitized output.

Use **Squash and merge** to land one commit per pull request. Check that the final title describes the whole change and leave the commit body empty.

## Publishing firmware

[Semantic Release](https://github.com/openlepus/openlepus/actions/workflows/release.yml) previews the next stable changelog on every push to main. Download the release-plan artifact for the full Markdown and version numbers. A manual **preview** can also target a published RC. Publication requires an explicit workflow dispatch on main.

The [planner](.github/release/plan.sh) runs Semantic Release against a disposable local mirror. It starts at the last stable tag reachable from the selected commit. For the first release it includes the entire history from the root commit and uses the planned version 0.0.1. Later releases use the Conventional Commits preset. RC numbers advance independently. Both channels include the full release range, even when stable and the last RC share a commit. The artifact contains CHANGELOG.md and RELEASE_NOTES.md. The release body shows breaking changes and category counts above the expandable commit history.

### Rehearse installation packaging

Check out the exact main SHA from the release plan in a clean worktree. A squash merge changes the SHA even when both trees match. Rebuild the [board factory pair](docs/bpi-r3-hardware.md#factory-identity-on-fresh-compact-media) and [persistent C2 app0](platform/rtos/trial.md#build-and-exercise-the-saved-profile) in separate fresh directories. Use the base version `v0.0.1` for both builds so stable promotion can keep the same firmware. Check the Linux build ID and ESP-IDF project version before staging. Reject a `dev-` prefix or a label derived from an older tag.

Restore the board build path in `OPENLEPUS_BUILD_DIR` and keep the ESP-IDF checkout in `IDF_PATH`. Download only `manifest.json` and `THIRD-PARTY-NOTICES.txt` from RC1 into `.local/rc1`. The packager checks their pinned hashes and the reused kernel, packages and radio libraries before carrying forward the dependency inventory.

```sh
bash .github/release/assets.sh stage .local/rehearsal v0.0.1-rc.2 "$(git rev-parse HEAD)" .local/hotspot-c2 .local/rc1
```

Inspect the Rescue image, Linux package, C2 application, notices, manifest and checksums in the new directory. Follow the [delivery checklist](docs/first-release.md) on these exact bytes. Compare the draft body, revision and six downloaded assets to the reviewed set. Verify the tag is still absent. When main advances, keep the draft SHA as the workflow revision. Only the persistent application is eligible. Test manual restoration on an unloaded unit before publishing a new build. Never distribute a booted image, a provisioned kit or emulator media.

### Publish a reviewed set

1. Stage the six reviewed files in a GitHub prerelease draft for the proposed RC tag. Set the target to the full main commit SHA. Leave the tag uncreated. Include English release highlights, operating instructions, recovery limits, direct source links and the SHA-256 of SHA256SUMS in the draft body. Keep the base version in firmware filenames. In manifest.json set `version` to the exact RC tag and `integrated_commit` to the target SHA. List the five other files in SHA256SUMS in bytewise filename order.
2. Run **prerelease** with the draft tag and the approved digest of SHA256SUMS. If main has advanced, set **revision** to the full reviewed commit SHA. The workflow checks main ancestry, both push workflows, the attachments and [versioned source downloads](https://github.com/openlepus/openlepus-sources). It appends the generated history, publishes the draft and verifies the public downloads.
3. After hardware acceptance and stable release approval, run **stable** with the published RC tag and its original checksum digest. The workflow targets the RC commit, even if main has advanced. It preserves all three firmware files and refreshes version metadata, checksums and release notes. Never reuse a published version.

The default token needs contents write and Actions read access only in the publish job. If the target revision changes workflow files relative to main, GitHub may require an authorized [release token](https://docs.github.com/en/rest/releases/releases#create-a-release) with workflow access. In that case use the optional RELEASE_TOKEN secret. If a run fails after publication, inspect the existing release before retrying.
