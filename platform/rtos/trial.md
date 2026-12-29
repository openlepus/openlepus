# Return to Safeboot on disposable media

This STA experiment keeps the [4 MiB partition table](esp32/safeboot.csv).
The factory application occupies 832 KiB at `0x10000`. The **only** OTA
slot is app0 at `0xe0000` with 2880 KiB. Returning to factory gives the
operator a recovery environment. Restoring the previous main firmware
requires a separate compatible image. Do not install the test builds.

## Boot and confirmation

1. The [adapter](esp32/main/trial.c) checks the layout, running and selected
   partitions and both app images. It compares single-line Fast Read with
   mapped reads of the recovery partition and both OTA sectors. The C2 build
   also checks the SHA-256 of the entire known factory partition. Invalid
   evidence blocks startup before changing the selector.
2. A matching app image digest in the NVS namespace `ol_trial` permits normal
   service. This also covers a reinstall of the identical image. No code
   formats NVS on an initialization error.
3. For a new image, select factory through ESP-IDF. Verify both erased
   OTA sectors and read back the boot selection before starting a one-shot
   ESP timer and networking. A reset now returns to factory. The timer
   restarts the guest after 300 seconds even without a browser.
4. Open `/trial` on an isolated lab link. The button sends a bodyless POST
   with the current trial token. A GET, wrong token, repeated confirmation
   or expired deadline cannot commit. The token is a request guard. Anyone
   with network access can obtain it.
5. The [owner](esp32/main/trial.mbt) stops the timer for an accepted
   commit, checks the deadline again, selects app0 and reads it back,
   then commits and reads back the image digest. A detected commit failure
   attempts to restore factory selection before reset. A cut between selection
   and receipt starts another trial. A cut after durable confirmation can
   keep the image even if the browser missed the response.

The [proved decisions](../../libs/model/plug/trial.mbt) trust the adapter.
An early hang before arming, a failed erase, a timer that cannot run or a
damaged factory image can prevent recovery. If one OTA sector survives an
interrupted erase, the bootloader may retry app0. No second known-good
main application is available. Confirmed boots have no automatic timeout.

## Reproduce from the repository root

Use the [build prerequisites](README.md#build-from-the-repository-root)
and fresh directories. Keep the ordinary single-app builds separate.
The C2 export checks the table digest, slot size and app-only flash manifest.
Use only the generated app file for offline inspection. SDK intermediates
include a bootloader and table for testing. The trial configuration blocks
the usual IDF flashing targets.

```sh
for target in c2 c3; do
  b=.local/trial-$target
  cmake -S platform/rtos/esp32 -B "$b" -G Ninja -DIDF_TARGET=esp32$target \
    -DSDKCONFIG="$PWD/$b/sdkconfig" -DVARIANT=STA \
    -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;trial.defaults" \
    -DPYTHON="$(which python)" -DPYTHON_DEPS_CHECKED=1
  if [ "$target" = c2 ]; then
    ninja -C "$b" -j5 app0-only
    python -m esptool --chip esp32c2 image_info "$b/export/app0.bin"
  else
    cmake -S platform/rtos/esp32 -B "$b" -DC2_MAP="$PWD/.local/trial-c2/plug.map"
    ninja -C "$b" -j5
  fi
done
(cd libs/model && MOON_WORK=off moon prove --deny-warn)
moon run tests/esp32/trial.mbtx --target native --deny-warn -- .local/trial-c3 --timeout
```

The [runner](../../tests/esp32/trial.mbtx) creates temporary NOR files,
boots the C3 IDF bootloader, and compares all bytes outside NVS and OTA
metadata across each run. The guest uses a second copy of the C3 program
as a factory boot witness. Its factory entry logs the actual partition and
returns before starting services. No plug backup is loaded into the VM.
Only the confirmation test forwards a port on loopback (18687).
Omit `--timeout` to skip the five-minute case.

The tests cover cold reset, a surviving OTA sector, a torn record, missing
OpenETH, corrupt images, rejected and accepted POSTs, persistent confirmation
and interrupted confirmation. OpenETH failure exercises recovery after a
network startup failure. Physical Wi-Fi association, the original C2
bootloader and Safeboot UI, flash timing and real power loss remain untested.
