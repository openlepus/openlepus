# Contributing to OpenLepus

Start with the [architecture](docs/architecture.md) and [development guide](docs/development.md). Keep the dashboard usable without internet access and preserve local recovery when a network change fails.

## Working on a change

- Start from an up-to-date `main`. Use a short branch name such as `fix/lease-display`. Include an issue number only when there is a matching issue in this repository.
- Keep shared data formats and validation in [the model](libs/model/). Isolate Linux, firmware and browser dependencies in their respective components. Keep the network controller independent of dashboard restarts.
- For interface changes, update English and Simplified Chinese together. Check [language selection](docs/i18n.md), narrow screens, both themes and reconnection in Chrome.
- Run the relevant [workspace checks](docs/development.md#workspace-checks). Review generated package interfaces. For changes to routing, boot or updates, run the relevant [guest](docs/testing.md) and [firmware](docs/firmware.md) tests.
- Use synthetic addresses and isolated guests. Keep private notes in `.local/`. Exclude credentials, personal network data, machine-specific paths, disk images and generated firmware from commits and uploads.

## Sharing a change

Use English for issues, pull requests, technical documentation and commits. Keep both [English](README.md) and [Simplified Chinese](README_zh_CN.md) introductions aligned.

Use a single Conventional Commits title describing the resulting behavior, for example `fix(dashboard): restore live readings after reconnecting`. Leave implementation details, task references and test logs out of commit messages.

Describe the user-visible effect and verification in the pull request. Distinguish host checks, virtual guests and physical devices. Include only reproducible observations and sanitized output.
