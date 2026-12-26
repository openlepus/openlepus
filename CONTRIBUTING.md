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
