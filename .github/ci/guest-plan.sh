#!/usr/bin/env bash
# An empty suite list skips ARM64 for documentation-only changes.
set -euo pipefail
full=(network native services efi boot media install rescue)
board=true
storage=false
full_trials=false
selected=("${full[@]}")
if [[ "$GITHUB_EVENT_NAME" == workflow_dispatch && "$HTTPS_BOOTS" != 0 ]]; then
  [[ "$HTTPS_BOOTS" =~ ^([1-9]|[1-4][0-9]|50)$ && "$BOARD_ONLY" != true ]]
  board=false
  selected=(first-https)
elif [[ -z "$TOOLCHAIN" ]]; then
  # A clean build or unidentified toolchain needs the serial fallback.
  selected=(all rescue)
elif [[ "$GITHUB_EVENT_NAME" == pull_request || "$GITHUB_EVENT_NAME" == merge_group ]]; then
  test -s "$RUNNER_TEMP/guest-paths"
  board=false
  selected=()
  while IFS= read -r -d '' path; do
    case "$path" in docs/*|*.md) continue ;; esac
    if (( ! ${#selected[@]} )); then selected=(smoke); fi
    case "$path" in
      apps/dashboard/public/transfer.js|apps/dashboard/settings.mbt|apps/dashboard/wireless.mbt|apps/dashboard/trial.mbt|tests/e2e/browser/routing/wireless.mbt)
        full_trials=true
        selected+=(network) ;;
    esac
    case "$path" in
      */moon.mod|*/moon.pkg|apps/network/command.mbt|apps/network/command_catalog/*|apps/manager/system/*)
        selected=("${full[@]}")
        board=true ;;
      apps/network/board.mbt|platform/boards/bpi-r3/*|tests/e2e/host/bpi_r3/*|tests/e2e/browser/routing/board.mbt|services/shell/*|services/diagnostics/*)
        board=true ;;
      apps/rescue/*|platform/uboot/*|platform/efi/rescue/*|platform/efi/tls/*|services/firmware/*|libs/model/rescue/*)
        board=true
        selected+=(rescue boot media install efi) ;;
      # Rescue embeds these assets and two Wasm modules with a 16,000-byte limit.
      apps/dashboard/public/mark.webp|apps/dashboard/public/diagnostics.js|apps/dashboard/diagnostics/*)
        selected+=(efi rescue) ;;
      apps/dashboard/public/transfer.js|apps/dashboard/recovery/*|apps/dashboard/transfer/*|apps/dashboard/transport/*|apps/manager/internal/scripts/*)
        selected+=(efi rescue install boot) ;;
      libs/web/*|libs/model/ui/*|apps/manager/rescue_pages/*|assets/*)
        selected+=(efi rescue install) ;;
      tests/e2e/host/rescue/*|tests/e2e/browser/routing/rescue*.mbt|apps/network/rescue*.mbt)
        selected+=(rescue boot media install) ;;
      apps/manager/internal/dashboard/update.mbt|apps/manager/internal/operations/*|apps/dashboard/update.mbt|platform/efi/loader/*)
        selected+=(efi boot install) ;;
      apps/network/internal/*|tests/service-layouts/*|tests/service-observer/*)
        selected+=(services) ;;
      apps/network/persistence.mbt|apps/network/store*.mbt|apps/network/router.mbt|apps/network/wireless.mbt)
        storage=true ;;
      apps/network/dhcpclient_fixture/*|tests/e2e/host/lan/dhcpclient_test.mbt)
        selected+=(network) ;;
      apps/network/dnsfixture/*|tests/e2e/host/lan/dns_forwarder_test.mbt) ;;
      apps/network/*/*)
        board=true
        selected+=(services) ;;
      apps/network/*.mbt|apps/daemons/*|apps/dashboard/*|apps/manager/*|libs/model/*) ;;
      services/router/*|services/control/*|services/feed/*|services/metrics/*|services/journal/*) ;;
      services/dnslookup/*|services/icmp/*|services/netlink/*) ;;
      tests/e2e/host/lan/embedded_lan_test.mbt|tests/e2e/host/lan/lan_reboot_test.mbt) ;;
      tests/e2e/browser/routing/wireless.mbt) ;;
      *)
        # Shared tooling, workflow changes and unclassified paths.
        selected=("${full[@]}")
        board=true ;;
    esac
  done < "$RUNNER_TEMP/guest-paths"
fi
if [[ " ${selected[*]} " == *" network "* ]]; then storage=false; fi
# Each media case owns its temporary disks. Keep the clean all-in-one runner serial.
if [[ " ${selected[*]} " == *" media "* ]]; then
  selected+=(media-checks)
fi
suites=$(jq -cn --args '$ARGS.positional | unique' "${selected[@]}")
jq -cn --argjson board "$board" --argjson storage "$storage" \
  --argjson full_trials "$full_trials" --argjson suites "$suites" \
  '{$board, $storage, $full_trials, $suites}' > "$RUNNER_TEMP/selection.json"
echo "ARM64 suites $suites, BPI-R3 $board, extra storage replay $storage, full trial override $full_trials" >> "$GITHUB_STEP_SUMMARY"
