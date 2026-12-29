# Return to Safeboot during an ESP32 trial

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
network startup failure. These guest tests cannot verify Wi-Fi association, the C2
bootloader, the Safeboot UI, flash timing or physical power loss.

## Physical STA trial

This opt-in build targets one 26 MHz ESP32-C2 with the verified recovery
image above. It disables Web confirmation. The timer runs even if there
is no usable station profile. There is no AP fallback, local DHCP or DNS
server, or physical relay control. Use an isolated network. The HTTP
interface has no authentication.

The [settings reader](esp32/main/saved_sta.c) mounts the 320 KiB volume
read-only and checks the 4096-byte Tasmota 16.1.0 settings file, CRC,
layout version 5 and active slot. Only the selected WPA2 personal profile
goes to the RAM-only Wi-Fi driver. The adapter clears its scratch space.
The driver scans for the saved network, uses HT20 and retries after
disconnect. The station gets its address by DHCP. Static addresses,
WPA3-only networks and other settings layouts are outside this trial.

Build the pages as above. For this run use ESP-IDF v5.5.5 with
riscv32-esp-elf esp-14.2.0_20260121 and a fresh build directory.

```sh
git clone --depth 1 --branch v2.11.2 https://github.com/littlefs-project/littlefs.git .local/littlefs
b=.local/idf-c2
cmake -S platform/rtos/esp32 -B "$b" -G Ninja -DIDF_TARGET=esp32c2 \
  -DSDKCONFIG="$PWD/$b/sdkconfig" -DVARIANT=STA \
  -DPYTHON="$(which python)" -DPYTHON_DEPS_CHECKED=1 \
  -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;trial.defaults;xtal26.defaults" \
  -Dpages="$OPENLEPUS_BUILD_DIR/pages" -DTRIAL_LITTLEFS="$PWD/.local/littlefs"
ninja -C "$b" -j7 app0-only
python -m esp_idf_size --format csv "$b/plug.map"
```

The exported application including the compressed dashboard occupied
630,464 bytes of the 2,880 KiB slot. Static D/IRAM was 92,748 bytes,
including 63,968 bytes of code. The physical 8-bit heap held 166,192
bytes. The startup minimum was 94,556 bytes free and the ready sample
was 96,252 bytes free. These samples precede and start the local minimum
monitor respectively. Ready does not imply a DHCP lease.

The browser displayed live station traffic, the lease, system information
and heap measurements. The C2 nano printf build needs explicit decimal
conversion of 64-bit counters and timestamps for valid JSON. Testing the
C3 guest alone did not reveal this failure.

With a browser open and an independent HTTP probe every five seconds,
46 samples between 35 and 270 seconds of uptime had a median of 86,880
bytes free. The minimum since ready was 66,572 bytes. The last response
reported 300.723 seconds of uptime. The original Safeboot page was
reachable about five seconds later without a confirmation or manual reset.

After a separate restoration, the bootloader and table, full Safeboot
partition and original main image matched their reference hashes. The
relay reported off. This check excludes mutable data such as NVS, where
earlier diagnostic builds recorded numeric station failure codes.

## Guarded power trial

Only the opt-in physical STA build with a fresh private PIN file drives
the non-inverted GPIO6 relay of the verified board. All other boards and
the guest keep simulated output. Check the board mapping first and leave
the outlet empty throughout the test. The [driver](esp32/main/power.c)
sets the output latch low before enabling the pin at application startup.
The timer locks out writes and deasserts the pin before restart. This
cannot guarantee the electrical state during ROM boot, a crash or factory
recovery. The reported state reflects the GPIO readback at command time.
There is no independent contact or voltage sensor in this build.

For one isolated lab run, create a private six-digit PIN before building.
Leading zeroes matter. The file is local to the operator. Keep it, the
image and the entire build directory private.

```sh
umask 077
node -p "require('node:crypto').randomInt(1000000).toString().padStart(6,'0')" >.local/trial.pin
```

Add `-DPOWER_PIN_FILE="$PWD/.local/trial.pin"` to the physical STA
build above. Use a fresh PIN and image for each run. The first power
command opens a dialog. Canceling leaves the output unchanged. The
device verifies the PIN on POST /unlock. Five consecutive wrong PINs
block new unlocks for 60 seconds. A successful unlock replaces the
previous session with a random 128-bit token. The page holds it in
memory only. Reloading or leaving discards the browser copy. A valid
session can still switch off during a cooldown. A session ends on the
device at the next successful unlock or restart.

The device checks direct commands against the active session. It rejects
duplicate credentials, cycling and confirmation. Never replay a command
after reconnecting. Read access remains public. HTTP provides no transport
security and the short PIN cannot protect a disclosed firmware image.
Use a trusted isolated network. This is unsuitable for unattended or
remote switching.

For the C3 fixture only, prepare a separate disposable build and public
test PIN with `printf '012345\n' >.local/guest.pin`. Add
`-DPOWER_PIN_FILE="$PWD/.local/guest.pin"` to the C3 trial configuration.
Run the fixture after building.

```sh
moon run tests/esp32/trial.mbtx --target native --deny-warn -- .local/idf-c3 --power
```

The fixture checks initial off, permitted on and off, unauthorized
commands, duplicate headers, cooldown, denied cycle and confirmation,
and factory selection after reset. It does not test physical GPIO.

A prior physical prototype used one-time tickets. The device reported
two on/off sequences and automatic return to Safeboot. The original
firmware was restored and verified. The PIN change has only been
exercised in the guest.
