# ESP32-C2 installation and recovery

This experiment keeps the [4 MiB partition table](esp32/safeboot.csv).
The factory application occupies 832 KiB at `0x10000`. The **only** OTA
slot is app0 at `0xe0000` with 2880 KiB. Returning to factory gives the
operator a recovery environment. Restoring the previous main firmware
requires a separate compatible image. Only use the board-specific app0
file on hardware. Keep the full guest images on disposable virtual media.

## Before a C2 trial

The installer must bring the restore application for the firmware currently
on the plug. OpenLepus cannot identify every installed build or provide a
universal replacement. The current saved hotspot build has no time limit.
Normal restarts keep OpenLepus. The published RC1 application still returns
to Safeboot after five minutes.

Use the existing vendor interface and trusted device records to check every
row before upload. Stop if a value is unknown or differs. A product label
alone cannot establish compatibility.

| Check | Verified configuration |
| --- | --- |
| Hardware | HYDIZI HY-ZGCZ008 batch 27, ESP32-C2 v2.0, 26 MHz crystal and 4 MiB flash |
| Wiring | Active-high relay on GPIO6 and BL0942 with MCU TX on GPIO18 and RX on GPIO10 |
| Storage | Exact [partition table](esp32/safeboot.csv), unencrypted, 320 KiB LittleFS, one 2880 KiB app0 slot |
| Recovery | SHA-256 of the entire 832 KiB factory partition including padding is `2423fddb0ae6af8032522f96586d4549f3399d422de13a71bbaa8972dc660bf6` |
| Saved network | Tasmota 16.1.0 settings layout 5, active WPA2 personal profile, 2.4 GHz and DHCP |

1. Record the installed version, board template, flash read mode and any
   local changes. Keep the settings backup and original application private.
   Check the application against a trusted digest for that build. This
   unit required a Fast Read patch. A stock file with the same version
   number is insufficient evidence.
2. Confirm that you can reach the vendor recovery interface and know how
   to upload the saved application from a local browser. Keep it available
   offline. Stop if the file, backup or return path is missing. A full flash
   dump, factory image or settings export cannot replace an app-only upload.
3. Disconnect the load for flashing. On the verified device, enter Safeboot
   through the vendor upgrade page and upload the app0 file without formatting.
   Keep the network private. For lab acceptance, perform a full restoration
   using the steps below and verify another reboot.

## Saved Wi-Fi hotspot for the experimental APSTA image

Use the same application on each [verified device](#before-a-c2-trial).
No extra file or individual build is required. Use only a private, trusted
uplink with an unloaded outlet. **The hotspot uses the upstream Wi-Fi
passphrase.** Only give access to people already trusted on that network.
A captured hotspot handshake also exposes the shared passphrase to the
risks of a second network. Do not show credentials in a recording.

1. Verify the active Tasmota WPA2 Personal profile and the recovery inputs.
   The trial reads the active profile from LittleFS without changing it.
   Use an 8–63 character printable ASCII passphrase. A raw 64-digit PSK
   cannot be reused with a different SSID. The saved SSID must differ
   from `OpenLepus-Plug`.
2. Startup validates the flash layout and images and reads the saved
   profile without writing to it. Unusable settings trigger recovery with
   the relay off. A valid profile allows local AP access even when the
   uplink is offline.
3. Join `OpenLepus-Plug` with the upstream Wi-Fi passphrase. Use one
   trial device at a time. Open `http://openlepus.plug/` on the AP.
   The [power dialog](#guarded-power-trial) prevents accidental clicks.
   Anyone with management access on either interface can control the relay
   or request recovery. Use an isolated network throughout.
4. Avoid uplinks overlapping `192.0.2.0/24`. A conflicting lease blocks
   Internet forwarding and triggers a return to recovery.
5. To switch back, disconnect the load, open `http://openlepus.plug/recovery`
   and confirm **Restart into Safeboot**. OpenLepus turns the relay off,
   selects and checks the factory partition, then restarts. The browser
   request may time out during reboot.
   Verify the vendor recovery page independently. Upload the checked
   original application without formatting storage, then verify the
   running version, retained settings, recovery access and output off.
   A reboot alone does not establish successful restoration.

### Recorded v0.0.1 hardware run

The [installation video](../../assets/demo/hy-zgcz008.mp4) follows one unloaded
HYDIZI HY-ZGCZ008 batch 27 plug. The ESP32-C2 ran a 728,704-byte app0
image built with ESP-IDF 5.5.5. The browser used the station connection.
The Linux test client used only `wlan0` in an isolated network namespace.

- **Addressing and DNS.** The client joined `OpenLepus-Plug` with an empty
  resolver configuration. DHCP supplied `192.0.2.100/24` for 60 seconds
  and `192.0.2.1` as both gateway and DNS server. The client applied the
  DNS option automatically. The default resolver answered `openlepus.plug`
  with `192.0.2.1` and resolved `mirrors.tuna.tsinghua.edu.cn`.
- **Metering.** With the relay off, the 60-second voltage chart continued
  to update. One sample reported 242.507 V, 0 mA and 0 W.
- **Recovery.** After the recording, Safeboot restored the saved Tasmota
  16.1.0 Fast Read application. Readback matched the boot region, Safeboot
  and application hashes before and after a further restart. Settings
  and recovery access were retained. The relay stayed off at 0 W.

The client requested the first 512 KiB and then the first 2 MiB of the
[Debian package index on the Tsinghua mirror](https://mirrors.tuna.tsinghua.edu.cn/debian/dists/stable/main/binary-amd64/Packages.xz)
over HTTPS. Each request used a fresh IPv4 curl process bound to `wlan0`.

| HTTP range (bytes) | Status | Bytes received | curl average (B/s) | Mbit/s |
| --- | --- | ---: | ---: | ---: |
| 0–524287 | 206 | 524,288 | 434,572 | 3.48 |
| 0–2097151 | 206 | 2,097,152 | 790,684 | 6.33 |

Each row is one end-to-end transfer. Multiply bytes per second by eight
and divide by one million for decimal Mbit/s. These short downloads do
not establish sustained throughput or radio capacity.

### Build and exercise the saved profile

Use the [C2 toolchain and LittleFS checkout](#physical-sta-trial) and
[generated pages](README.md#build-from-the-repository-root). Start in
a fresh directory without any private build inputs. Set the base version
explicitly. Otherwise ESP-IDF may derive an older RC label from Git.

```sh
b=.local/hotspot-c2
cmake -S platform/rtos/esp32 -B "$b" -G Ninja -DIDF_TARGET=esp32c2 \
  -DSDKCONFIG="$PWD/$b/sdkconfig" -DVARIANT=APSTA \
  -DPYTHON="$(which python)" -DPYTHON_DEPS_CHECKED=1 \
  -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;trial.defaults;xtal26.defaults;router.defaults;internet.defaults" \
  -Dpages="$OPENLEPUS_BUILD_DIR/pages" -DTRIAL_LITTLEFS="$PWD/.local/littlefs" \
  -DSAVED_HOTSPOT=ON -DINTERNET_TRIAL=ON -DPROJECT_VER=v0.0.1
ninja -C "$b" -j7 app0-only
```

Check `project_version` in `$b/project_description.json` and the target,
image checksum and validation hash in the app-only export. Keep the ELF,
settings and original application private. Only `export/app0.bin` is the candidate. To test the file reader and
authorization with two independent volumes, switch to the C3 guest SDK.
The guest uses OpenETH and a simulated output. It cannot verify radio
association, AP key installation, physical switching or meter readings.

```sh
b=.local/hotspot-c3
cmake -S platform/rtos/esp32 -B "$b" -G Ninja -DIDF_TARGET=esp32c3 \
  -DSDKCONFIG="$PWD/$b/sdkconfig" -DVARIANT=STA \
  -DPYTHON="$(which python)" -DPYTHON_DEPS_CHECKED=1 \
  -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;trial.defaults" \
  -Dpages="$OPENLEPUS_BUILD_DIR/pages" -DTRIAL_LITTLEFS="$PWD/.local/littlefs" \
  -DSAVED_HOTSPOT=ON
ninja -C "$b" -j7
moon run tests/esp32/trial.mbtx -- "$b" --hotspot .local/littlefs
moon run tests/esp32/trial.mbtx -- "$b" --restore .local/littlefs
```

The restore case verifies an unchanged flash image across a normal boot,
restarts the guest, waits past the original five-minute deadline, switches
the simulated output and requests recovery through the browser endpoint.
The C3 factory witness cannot verify a C2 vendor application write.

## Boot and confirmation

The following steps apply to the original timed confirmation fixture.
The persistent build skips the timer, receipt and confirmation flow.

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
The C2 export checks the table digest, slot size, unencrypted app-only flash manifest and exact image length. It uses ESP-IDF’s esptool 4 to verify the chip, flash size, project, linked ELF digest, checksum and application digest. These checks cover the local build. They cannot identify the attached board or verify its recovery partition.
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
Confirmation and power tests use loopback port 18687.
Omit `--timeout` to skip the five-minute case.

Keep `IDF_PATH` set and use the ESP-IDF Python environment with
`esp_idf_nvs_partition_gen`. The runner generates a valid but incompatible
layout and checks that rejection leaves the entire flash unchanged. It
compares matching and stale confirmation records. The guarded fixture
must arm recovery even with a matching record.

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

The guarded physical STA and APSTA profiles drive
the non-inverted GPIO6 relay of the verified board. All other boards and
the guest keep simulated output. Check the board mapping first and leave
the outlet empty throughout the test. The [driver](esp32/main/power.c)
sets the output latch low before enabling the pin at application startup.
The shutdown handler locks out writes and deasserts the pin before restart. This
cannot guarantee the electrical state during ROM boot, a crash or factory
recovery. The reported state reflects the GPIO readback at command time.
There is no independent contact or voltage sensor in this build.

For an unloaded switching check, record the output state and fresh meter
readings before a command, during three 30-second on intervals and for
eight seconds after each off command. Log elapsed time from each acknowledgement,
current, active power, line voltage and cumulative energy. Compare the first
few seconds with the rest of each on interval. The [meter](../../libs/model/plug/meter.mbt)
can report the same sample across several HTTP responses. Off-state current
and power are gated. A brief reading alone cannot establish a voltage spike.
Stop on sustained unexpected readings or any abnormal behavior. Verify
output off and the saved recovery path before leaving the bench.

For a separate STA or SETUP experiment enable `-DPOWER_TRIAL=ON`.
The saved hotspot profile already enables the guarded output. The first
switch action in a page asks for confirmation in the current language.
Cancel or dismiss to leave the output unchanged. The page checks the
observed state again before submitting the action. Subsequent changes
on that page are immediate. Reloading or leaving discards the page token.

A confirmed page obtains a boot-scoped token using a bodyless POST to
`/power/confirm` with `X-OpenLepus-Power: confirm`. Other confirmed pages
share that boot token. Restart invalidates it. The device rejects missing,
duplicate or stale headers, cycling and trial confirmation. Reconnection
must never replay a command. The token guards against stale commands.
It does not authenticate users or provide transport security. Keep the
network isolated. This is unsuitable for unattended or remote switching.

For the simulated C3 output, add `-DPOWER_TRIAL=ON` to the C3 trial
configuration and run the fixture after building.

```sh
moon run tests/esp32/trial.mbtx --target native --deny-warn -- .local/idf-c3 --power
```

The fixture checks initial off, permitted on and off, unauthorized
commands, duplicate headers, multiple pages, denied cycle and trial confirmation,
and factory selection after reset. It does not test physical GPIO.

A prior physical prototype used one-time tickets. The device reported
two on/off sequences and automatic return to Safeboot. The original
firmware was restored and verified. The previous physical prototype used different access controls.

## Physical setup AP trial

The guarded SETUP build runs the five-minute recovery timer even when no
station joins. It creates a WPA2 AP on channel 6 for up to four stations.
It uses neither a STA uplink nor the vendor settings reader. The AP driver
uses RAM storage. The [adapter](esp32/main/ap.c) waits for the interface
before binding DHCP and DNS to it. The SDK DHCP server is disabled.
The [OpenLepus services](esp32/main/lan.mbt) offer a 60-second lease
without a default gateway and answer local A queries for `openlepus.plug`.
The host can query the advertised resolver explicitly without changing
its default route or DNS configuration.

Use the same SDK, generated pages, verified board
and empty outlet requirements as above. Generate a separate temporary
WPA2 passphrase per build. Keep the build directory and firmware private.
The passphrase is embedded in the image. The network name consists of
`OpenLepus-` followed by the first eight hex digits of the SHA-256 digest
of the passphrase without its trailing newline.

```sh
umask 077
openssl rand -hex 12 >.local/ap.pass
b=.local/idf-c2
cmake -S platform/rtos/esp32 -B "$b" -G Ninja -DIDF_TARGET=esp32c2 \
  -DSDKCONFIG="$PWD/$b/sdkconfig" -DVARIANT=SETUP \
  -DPYTHON="$(which python)" -DPYTHON_DEPS_CHECKED=1 \
  -DSDKCONFIG_DEFAULTS="sdkconfig.defaults;trial.defaults;xtal26.defaults" \
  -Dpages="$OPENLEPUS_BUILD_DIR/pages" -DPOWER_TRIAL=ON \
  -DTRIAL_AP_FILE="$PWD/.local/ap.pass"
ninja -C "$b" -j7 app0-only
```

For the C3 power fixture use SETUP with the power option above and
the matching C2 map. Omit the AP file. The guest uses OpenETH and virtual
links. It cannot measure the physical AP driver.

On the verified C2 the exported image was 644,304 bytes. Static D/IRAM
used 92,896 bytes, including 63,968 bytes of code. The 8-bit heap held
166,064 bytes with 89,876 bytes free at ready. A station obtained a
lease, renewed it and resolved the local name. The browser displayed
the setup profile, one active lease and DNS answers. The operator used
the earlier control flow and the observed GPIO state changed from off to on and
back to off. No loaded switching or independent voltage test was performed.

With the dashboard open and an independent client polling hardware and
output roughly once per second, 222 samples between 60 and 300 seconds
of uptime had a median of 78,448 bytes free. The median largest block
was 73,728 bytes. The minimum since ready was 59,156 bytes. The first
and last 30-second windows in that interval had free medians of 78,748
and 78,276 bytes. This short trial cannot establish long-term stability.
The figures precede the compact switch styling.

The first renewal client lacked permission to bind its privileged port.
After correcting the test client, eight renewals succeeded. The last
hardware sample reported 299 seconds of uptime. The original Safeboot
page returned without confirmation. After a separate restoration, the
bootloader and table, factory partition and original main image matched
their reference hashes. The restored relay reported off.

## Local discovery and meter trial

The [physical adapter](esp32/main/wifi.c) binds UDP 5353 to the sole
Wi-Fi interface and uses the shared [mDNS responder](../../libs/model/service/dns/mdns.mbt)
to probe and announce the current IPv4 address of `plug.local`.
The AP accepts queries from the setup pool. STA accepts other unicast
hosts on its current subnet. A client with several addresses on one
interface may need to select the leased source for multicast.
The device samples link addressing every 500 ms and closes the old socket
when it observes loss or replacement of the address. It probes again
after joining the new group. A conflicting name stops advertisements.
The C3 guest does not claim this name.

The guarded STA and setup trials use UART1 at 4800 8N1 on the verified board
(TX GPIO18, RX GPIO10). Every 500 ms the device requests a BL0942 frame.
The [decoder](../../libs/model/plug/meter.mbt) checks the header and checksum
and uses the board's voltage, current and power divisors of 15187, 251213
and 596. The snapshot exposes mV, mA, absolute mW and estimated mWh.
A failed read does not become a zero. The next poll after two seconds
without a valid sample marks the readings stale. Energy integrates
adjacent valid readings up to two seconds apart, without persistence
or vendor history. Only integrate between consecutive accepted readings
while the relay is on and power exceeds one watt. Smaller loads show
zero watts and amps. Discard the pending frame on transitions. Line voltage
is independent of the relay state and cannot verify the outlet voltage.

The first metering build (667,936 bytes, static D/IRAM 97,032 bytes)
was measured with an unloaded outlet. A multicast query sourced from
the lease resolved the host and the browser loaded its dashboard.
The 8-bit heap held 161,920 bytes. It had 85,568 bytes free at ready,
a median of 72,328 bytes free across 223 samples between 60 and 300
seconds, and a low of 45,176 bytes. The median largest block was 69,632
bytes. No confirmation was sent. Factory recovery was reachable 307
seconds after upload. The restored vendor images matched their backups.
These measurements predate the one-watt gate, DNS rename and chart.
The revised build uses 668,480 bytes and 97,096 bytes of static D/IRAM.
Its live heap and loaded accuracy have not been measured.

The page builder selects interface, resolver and lease components by
profile. SETUP shows AP traffic, STA shows the uplink and the router
fixture includes both ports. The browser keeps at most 61 electrical
samples over 60 seconds. Switching languages preserves the page session.
A second tab can read relay state without reserving another event stream.

## Station discovery and metering

The unconfirmed C2 station image (663,872 bytes, static D/IRAM 97,080
bytes) joined an existing Wi-Fi network. Three multicast queries resolved
`plug.local`. A client loaded the compressed dashboard at the resolved
address with the hostname in the Host header. The workstation browser
used the address directly because local multicast resolution was disabled.
The unloaded relay switched and the meter reported zero power at rest.

The 8-bit heap held 161,872 bytes with 90,192 bytes free at ready. Across
216 samples from seconds 60 through 299, median free space was 78,660
bytes and the median largest block was 73,728 bytes. The low since ready
was 62,236 bytes. Factory recovery was reachable 308 seconds after upload.
The restored boot, recovery and application images matched their backups.

The subsequent station dashboard reads the current AP and DHCP client
state. The remaining lease is an estimate from the stack's lease timer.
The revised C2 image uses 666,000 bytes and 97,400 bytes of static D/IRAM.
The QEMU OpenETH client obtained a 24-hour lease. Missing radio readings
remain blank (—). Live radio fields and heap for this revision still need
a physical trial. SETUP and STA remain separate builds.

## Simultaneous AP and station trial

APSTA is a separate C2 build for the verified board. Use the guarded
station inputs with a fresh AP passphrase, append `router.defaults` to
the configuration defaults and select `APSTA`. Supply `TRIAL_PEER_FILE`
as a private file containing the dotted IPv4 address of a controlled
on-link UDP echo endpoint. Keep both that file and the image private.
The original recovery partition is selected before networking. This build
cannot confirm itself or persist Wi-Fi settings.

The station uses the saved upstream credentials and the SDK DHCP client.
The WPA2 AP follows the station channel. Its SDK DHCP server is disabled.
Only the AP binds UDP 67 and 53. It advertises the AP address as gateway
and serves the local record `openlepus.plug`. Only the station publishes
`plug.local`. Management is reachable on both interfaces. The two subnets
must be distinct.

The [lwIP hooks](esp32/main/forward.c) reject direct upstream routes into
the AP subnet before reverse translation. Only UDP between the four pool
addresses and the specified peer on port 19081 can be forwarded. The
16-entry NAPT table belongs to lwIP. The address filter does not authenticate
a lease holder. Use a private test network. This profile provides neither
general Internet access nor upstream DNS recursion.

To check the path, send a random payload from an AP lease to the echo
endpoint using the AP gateway. Verify the station source address, mapped
port and decremented TTL at the peer. Return the reversed payload and
verify the original address and port at the AP client. Check that an
adjacent destination port receives nothing. Independently query local DNS
and renew the AP lease while checking the station sockets with unicast
DNS and DHCPINFORM. Avoid sending DHCP broadcasts on the upstream network.

The unconfirmed C2 image used 693,680 bytes of flash and 97,488 bytes of
static D/IRAM. The station received a 12-hour lease. The AP served two
leases and the controlled client renewed nine times. Both upstream UDP
probes returned port unreachable. The echo exchange passed 82 consecutive
round trips. The adjacent port received no forwarded traffic.

With the dashboard open, the 8-bit heap held 161,456 bytes. Free space
at ready was 82,380 bytes. Across 222 samples from seconds 60 through
299, median free space was 67,332 bytes and the median largest block
was 64,512 bytes. Minimum free space since ready was 48,052 bytes.
Median free space with one and two leases was 68,120 and 65,536 bytes
respectively. These windows include different workloads. The measurement
does not establish a per-client cost or sustained throughput. The recovery
page was reachable 307 seconds after upload.
The restored boot region, factory recovery and vendor application matched
the backups. The restored relay was off.

## Guarded Internet trial

The separate build-time APSTA experiment retains the private WPA2 hotspot, station
credentials and automatic five-minute return to factory recovery.
It allows connected clients to use the upstream Internet connection. Use
only trusted test clients. The baseline APSTA build keeps its echo-only
policy. For the Internet trial set `INTERNET_TRIAL=ON`, append
`internet.defaults` after `router.defaults` and omit `TRIAL_PEER_FILE`.
Use a separate build directory. The C2 [filter](esp32/main/forward.c)
allows unfragmented IPv4 TCP and UDP between the downstream pool and
external addresses. It excludes the on-link upstream subnet, private,
shared, link-local and reserved ranges. The AP and station management
addresses remain local endpoints. No inbound port mappings are installed.

The AP serves its local name before dispatching recursive questions to
the [shared forwarder](../../libs/model/service/dns/forward.mbt). The
[adapter](esp32/main/upstream.mbt) allows four pending queries, four cache
entries and 1.8 seconds per query. Each exchange uses a fresh connected
UDP socket bound to STA. Observed address or resolver changes invalidate
outstanding requests and cached answers. Upstream TCP retry on truncation
is unavailable. The C3 router peer tests TCP translation on virtual links.
Radio operation, public access and DNS transport require separate tests.

The dashboard samples lwIP's active TCP and UDP mapping counts and
cumulative forced evictions on the TCP/IP thread. A mapping can outlive a
request. Eviction does not establish that a particular request failed.
The 64-entry limit and Wi-Fi buffers make this a short experiment.

### Physical observations

The C2 image used 716,080 bytes of flash and 98,336 bytes of static
D/IRAM. A hotspot client queried the AP for a public name. Unicast DNS
and DHCPINFORM to the station remained unreachable. The phone opened
public sites with cellular data disabled. In one 101-second interval the
AP sent 39.54 MB while the management client's wireless interface received
0.11 MB. Interface counters cannot identify the application.

Three separate single-stream HTTPS downloads of 2,000,000 bytes and
uploads of 1,000,000 random bytes from the computer through the AP returned
HTTP 200. Median payload rates including connection setup were 5.13 and
3.41 Mbit/s respectively. These are end-to-end observations, not phone
benchmarks or radio capacity estimates.

The 8-bit heap held 160,608 bytes, with 75,596 free at ready. Across
206 samples from seconds 60 through 299, median free space was 55,742
bytes and the median largest block was 38,912 bytes. The low-water mark
since ready was only 1,304 bytes. The table was full in 125 samples and
reported 248 forced evictions by the last sample. Further load testing
needs to address buffer pressure and mapping lifetime together.

No confirmation was sent. Recovery was reachable 310 seconds after
upload. The restored boot, factory and main application regions matched
the backups. The relay was off.

### Reducing memory pressure

Start with a fresh SDK configuration so previous values do not override
[the current limits](esp32/internet.defaults). The first tuning run capped
dynamic Wi-Fi receive and transmit buffers and the TCP/IP receive mailbox
at 12 each instead of 32. Smaller limits leave less room to absorb bursts.
The current build uses 16 for all three.

The 64-entry table now checks expiry every second. The lwIP disconnected
TCP threshold is five seconds of inactivity for mappings with a reset,
an acknowledged FIN or no observed SYN-ACK. Slow handshakes and half-closed
streams can lose a mapping. Established TCP inactivity, UDP expiry and
the local TCP stack's maximum segment lifetime are unchanged. The isolated
router guest exercises the same thresholds using an answered and an
unanswered SYN across two DHCP renewal intervals.

The revised C2 image measured 716,560 bytes (+480), with static D/IRAM
unchanged at 98,336 bytes. The heap was 160,608 bytes with 75,664 free
at readiness. For three HTTPS transfers per direction through the AP,
median download fell from 5.13 to 3.20 Mbit/s and upload from 3.41 to
2.82 Mbit/s including setup. Minimum free heap through the benchmark rose
from 2,332 to 22,488 bytes. All benchmark mappings cleared by uptime 66 s.

During phone playback, median free heap was 54,956 bytes and the trial
low was 15,456 bytes. Over 79 seconds the station received 13.64 MB and
the AP sent 13.66 MB while the test computer received only 0.09 MB.
This is aggregate traffic. The operator reported longer startup buffering
and smooth playback thereafter. In the first roughly 80 seconds with a
second lease, peak occupancy fell from 64 to 54 and forced evictions from
34 to zero. Workloads differed and the revised phone session was shorter.
These observations do not isolate the effects of individual settings.

Without confirmation, vendor recovery was reachable 310 seconds after
upload. After restoration the boot, factory and main application regions
matched the backups and the relay was off.

### Comparing intermediate queue limits

Only the three limits changed from 12 to 16. The 64-entry NAT table and
expiry rules stayed the same. Both C2 builds used 716,560 bytes of flash
and 98,336 bytes of static D/IRAM. The 16-entry build had 75,660 of
160,608 heap bytes free at readiness.

| Limit | Median download | Median upload | Minimum free heap through benchmark |
| ---: | ---: | ---: | ---: |
| 12 | 3.20 Mbit/s | 2.82 Mbit/s | 22,488 bytes |
| 16 | 3.73 Mbit/s | 3.01 Mbit/s | 14,296 bytes |

Three HTTPS transfers per direction included connection setup, with
2 MB per download and 1 MB per upload. Median download time to first
byte was about 0.94 s in both runs. Median time to receive 2 MB fell
from 4.99 s to 4.29 s. These timings describe the benchmark endpoint.
They exclude DNS lookup and do not measure the first decoded video frame.

For the first 79 seconds after the second lease, with no concurrent
benchmark, AP transmission was 13.62 MB compared with 13.66 MB at 12.
The laptop received only 0.10 MB. Median free heap rose slightly from
54,956 to 56,072 bytes, but minimum free heap fell from 15,456 to 6,624
bytes. Peak table occupancy was 61 of 64 with no forced evictions.
The operator felt playback might have improved. Player timing was
unavailable and the content was uncontrolled.

After that window a separate client measured buffer fill through the AP
using the same Cloudflare endpoint over HTTP/1.1. Five fresh connections
per size took a median 1.93 s for 512 KiB (1.85–2.21 s) and 2.95 s for
1 MiB (2.91–2.98 s). A separate sequence of eight 1 MiB downloads opened
one TLS connection. The first took 2.83 s. The next seven reused it and
took a median 2.03 s (1.91–2.15 s), averaging 4.16 Mbit/s in aggregate.
All 18 responses returned HTTP 200 and the expected byte count. These
extra tests ran only at 16. The 12-entry run has no equivalent series.

The trial was left unconfirmed. Vendor recovery responded 307 seconds
after upload. The restored boot, factory and main application regions
matched their backups and the relay was off.
