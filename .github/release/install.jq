.artifacts["openlepus-v0.0.1-bpi-r3-live.itb"] as $previous |
.artifacts[$app] as $c2 |
{
  version: $version, stage: "prerelease candidate", integrated_commit: $sha,
  source: ("https://github.com/openlepus/openlepus/tree/" + $sha),
  release_notes: ("https://github.com/openlepus/openlepus/releases/tag/" + $version),
  sdk, notices: $notices,
  corresponding_sources: (.corresponding_sources + {compact: {
    url: "https://github.com/openlepus/openlepus-firmware/releases/download/firmware-v0.0.1-rc.2/bpi-r3-source.tar.gz",
    sha256: "60d5bd059295a8f7e019ac1df47aa10291910f9fecb4f284f38d2479deff0e99"
  }}),
  artifacts: {
    ($rescue): ($image + {
      target: "BPI-R3 2 GB DDR4, fresh SD, Compact A/B, 512-byte sectors",
      layout: $board, firmware: "firmware-v0.0.1-rc.2",
      recovery: "Keep the original card. Leave both GPTs at their image offsets."
    }),
    ($linux): ($system + {
      target: "BPI-R3 SD, unsigned Web Rescue upload on an isolated LAN",
      requires: $rescue, linux: $previous.linux, packages: $previous.packages,
      recovery: "Retry the identical package. An unconfirmed trial falls back to the previous confirmed slot."
    }),
    ($app): ($plug + ($c2 | {target, sdk, idf_commit, radio_archives, app0}) + {
      elf: $elf, profile: "APSTA, saved WPA2 network, Tasmota 16.1.0 layout 5",
      recovery: "Normal restarts keep OpenLepus. To restore, use /recovery and upload the original application in Safeboot."
    } | .app0.mode = "persistent")
  }
}
