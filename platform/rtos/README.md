# ESP32-C2 smart plug on FreeRTOS

OpenLepus supports the ESP32-C2 smart plug running FreeRTOS. Station, setup AP and simultaneous AP and station modes have been tested on a physical plug. The [Linux router](../../docs/platforms.md) remains the v0.0.1 release target.

**Never flash a full guest image to the plug.** The default build uses a disposable 4 MiB layout with
its own bootloader and partition table. It does not preserve a plug's original
firmware, calibration data or recovery partitions. The default relay is simulated. The [guarded power trial](trial.md#guarded-power-trial)
uses a separate, board-specific build.
The default build has no authenticated management, credential enrollment or production updater.
The [Safeboot guide](trial.md) separates disposable QEMU media from a
[physical STA trial](trial.md#physical-sta-trial), an isolated
[setup AP trial](trial.md#physical-setup-ap-trial) and a guarded
[APSTA trial](trial.md#simultaneous-ap-and-station-trial) on one verified plug.

The experimental [saved hotspot](trial.md#saved-wi-fi-hotspot-for-the-experimental-apsta-image)
reuses the upstream Wi-Fi passphrase without embedding it in the application.
Anyone who can reach its management page can confirm and switch power
or request Safeboot. The saved hotspot build has no expiry and keeps OpenLepus
across restarts. To switch back, use the recovery page and upload the saved
original application in Safeboot.

## One profile per boot

| Build | Network roles | Exclusions |
| --- | --- | --- |
| STA (default) | Station with ESP-IDF DHCP client. Connect only with a saved SSID. The C2 advertises plug.local via IPv4 mDNS after acquiring an address. | No AP fallback, DHCP server, DNS server, packet fixture or forwarding. |
| SETUP | AP only. OpenLepus leases 192.0.2.100–103 for 60 seconds and answers openlepus.plug at 192.0.2.1. The physical AP also claims plug.local via IPv4 mDNS. | No default gateway option, station, uplink or forwarding. |
| APSTA | Board-specific C2 builds only. STA obtains an upstream lease and publishes plug.local. The AP serves DHCPv4 and local DNS. Only the Internet trial also forwards DNS queries upstream over UDP. | Default forwarding is limited to the UDP echo peer. The [Internet trial](trial.md#guarded-internet-trial) explicitly replaces that path with public IPv4 TCP and UDP. No static port mapping. |
| ROUTER | C3 guest fixture only. Two virtual links, OpenLepus WAN DHCP client and a 16-entry lwIP NAPT table. | No Wi-Fi routing. Only test UDP and TCP handshake traffic to a fixed peer while the test lease is valid. |

The [device loop](esp32/main/device.mbt) owns relay state and the simulated relay’s
monotonic cycle timer. The same MoonBit task runs the [Web state machine](esp32/main/web.mbt),
the network services and the sample scheduler. The socket adapter waits for
readiness for at most one RTOS tick. Each turn handles at most one HTTP I/O
step, then services the network and timers. A partial request has two seconds
to complete. A download advances by up to 4096 bytes per turn and closes
after two seconds without progress. The device checks the [proved policy](../../libs/model/plug/policy.mbt)
before starting services. The [physical Wi-Fi pump](esp32/main/wifi.mbt)
shares mDNS and guarded BL0942 sampling across STA, SETUP and APSTA. A mode change requires a fresh build and boot.
The [setup adapter](esp32/main/ap.c) requires WPA2 AP credentials,
disables the SDK DHCP server before creating the AP and binds both UDP sockets
to that interface. Without AP credentials startup fails closed. The socket
adapter and [guest fixture](esp32/main/router.mbt) share [lease and DNS
decisions](esp32/main/lan.mbt). The proof assumes correct profile selection,
interface identity and socket binding. It does not cover drivers or packet I/O.

[HTTP](esp32/main/http.mbt) uses moonhttp with a 1536-byte input limit, one
ordinary connection at a time, bodyless requests and two SSE subscribers. The
browser runs the [MoonBit JS dashboard](../../apps/dashboard/plug/). Disconnecting
the browser does not stop a cycle. Use only an isolated lab.

The page follows the browser language (Chinese or English). It opens one
`GET /events?dashboard` stream. Relay changes are sent immediately. Hardware
and available lease details share one sample per second across readers.
The relay-only `/events` endpoint uses the same two slots. A slow reader is
disconnected on a short write. Additional subscribers receive HTTP 503 and
the dashboard retries with backoff up to 15 seconds. Commands use the
ordinary HTTP slot.
The profile number is 0 for STA, 1 for SETUP, 2 for ROUTER and 3 for APSTA. CPU frequency
is in Hz and uptime in seconds. Flash size zero means unavailable. The
8-bit heap counters report bytes, including minimum free space since ready
and the largest free block. QEMU reports the simulated CPU and virtual flash
with the C2 heap budget. These values do not describe a physical plug.

The [shared dashboard renderer](../../libs/web/pages/page.mbt) generates
the network view, system information and styles for both devices. The
plug dashboard includes the [relay controller](../../apps/dashboard/plug/power.mbt) in `app.js`
and keeps up to 61 metering samples over 60 seconds and 31 traffic samples over 30 seconds.
Static responses use prebuilt gzip streams.
Use `curl --compressed` for those files. Clients that explicitly
exclude gzip receive 406. JSON and events remain uncompressed.

The chip model and core count come from ESP-IDF chip information. Architecture,
IDF and FreeRTOS versions describe the linked build. The `rx` and `tx` arrays
hold byte counts for the SDK interface, virtual LAN and virtual WAN in that
order. APSTA uses the first two slots for station and AP respectively.
Physical counts use ESP-NETIF events, which can be dropped under load.
Guest link counts use IP record lengths, excluding the management transport.
The plug chart labels its axis ceiling separately from the live or selected
sample. Rates use decimal kbps or Mbps. Directional totals use KiB or MiB
over the displayed interval of up to 30 seconds. The totals describe the
whole visible window even when inspecting a single point.
STA measures this device only. APSTA plots station traffic. SETUP plots AP traffic, and ROUTER plots virtual WAN.
The DHCP count includes unexpired leases. DNS counts generated replies.
Unavailable gateway and interface addresses display a dash.

### DHCP on the dashboard

WAN shows the DHCP client. Expand it for the upstream server, lease
duration and remaining time. The ROUTER guest reports its virtual grant
independently of the OpenETH management address. When the grant expires,
the dashboard clears its address and deadlines. The guest fixture does
not install a gateway or resolver on that link.

LAN shows the DHCP server and active lease count. WLAN AP identifies a
wireless LAN, while the guest labels its simulated link as virtual. The
[lease list](../../libs/web/pages/) and its
[row renderer](../../apps/dashboard/components/leases.mbt) are shared
with the Linux dashboard. A lease is not an association or reachability
check.

On SETUP, APSTA and ROUTER, `GET /leases` returns the pool configuration
and at most four unexpired bindings. STA returns 404. The page receives the
pool with each hardware sample. Each row carries
IPv4 address, MAC address, remaining seconds and an optional hex-encoded
hostname of at most 63 bytes. Missing, malformed or longer names display
a dash. Client identifiers are omitted. As with `/hardware`, anyone with
access to the management interface can read this information.

## Build from the repository root

Select the [pinned stable SDK](../../docs/development.md#moonbit-sdk) in a fresh Bash shell. Keep its separate build directory and clear any legacy compiler or sysroot overrides. Use Node.js 22 or newer, npm and gzip. The Web installer supplies the locked esbuild binary.

ESP-IDF compiles the device from MoonBit Native C output. The dashboard and relay controller share one MoonBit JS bundle. The ARM64 LLVM toolchain is unnecessary for this build. Use ESP-IDF v5.5.2 with its RISC-V toolchain, Python environment and Espressif QEMU 9.2.2 for the C3 guest below. Follow the [C2 trial instructions](trial.md) for the board-specific ESP-IDF version.

```sh
bash tools/setup/install-web.sh
export PATH="$PWD/tests/e2e/node_modules/.bin:$PATH"
moon build apps/dashboard/plug --target js --release --deny-warn --target-dir "$OPENLEPUS_BUILD_DIR"
moon run apps/manager/build_plug --target-dir "$OPENLEPUS_BUILD_DIR"
target=c3
variant=SETUP
b=.local/$target$variant
defaults=sdkconfig.defaults
if [ "$variant" = ROUTER ]; then defaults="$defaults;router.defaults"; fi
cmake -S platform/rtos/esp32 -B "$b" -G Ninja -DIDF_TARGET=esp32$target \
  -Dpages="$OPENLEPUS_BUILD_DIR/pages" \
  -DSDKCONFIG="$PWD/$b/sdkconfig" -DSDKCONFIG_DEFAULTS="$defaults" \
  -DVARIANT="$variant" -DPYTHON="$(which python)" -DPYTHON_DEPS_CHECKED=1
ninja -C "$b" -j6
python -m esp_idf_size --format csv "$b/plug.map"
wc -c "$b/plug.bin"
```

Use distinct directories per variant. For C2 select c2 and stop after sizing.
Regenerate the pages after editing shared components. The firmware embeds five gzip streams for the HTML, CSS, JS, icons and logo. Use the build output to check the application size for each profile. Application sizes exclude the bootloader and partition table. Check runtime heap separately in the guest or on the target board.

## Run only the C3 guest

OpenETH carries management and the test transport. Its DHCP client belongs to
the emulator harness. The peer supplies tagged IPv4 packets over loopback TCP
to represent AP and uplink ingress. No Wi-Fi association, real broadcast
delivery, C2 dynamic memory or electrical behavior is tested.

```sh
(
  cd "$b" || exit 1
  python -m esptool --chip esp32c3 merge_bin -o virtual.bin --fill-flash-size 4MB @flash_args &&
  qemu-system-riscv32 -machine esp32c3 -nographic \
    -nic user,model=open_eth,restrict=on,hostfwd=tcp:127.0.0.1:18184-:80,hostfwd=tcp:127.0.0.1:19070-:9070 \
    -drive file=virtual.bin,if=mtd,format=raw,snapshot=on
)
```

To test the dashboard on a fresh SETUP guest with its mock relay off, run
`moon -C tests/e2e/browser run plug --target js` in another terminal after
MEM ready. Set `OPENLEPUS_PLUG_PORT` if the forwarded port differs from 18184.
Two pages observe a cycle while a third waits for a stream slot. After the
first page closes, the third page connects and switches the mock relay off.

After MEM ready, use another terminal at the repository root. Expect off,
on, off and then on. Open http://127.0.0.1:18184/ in a browser.

```sh
curl -fsS http://127.0.0.1:18184/state
curl -fsS -X POST http://127.0.0.1:18184/on
curl -fsS -X POST http://127.0.0.1:18184/cycle
sleep 1.5
curl -fsS http://127.0.0.1:18184/state
```

Run the [independent peer](../../tests/esp32/peer.c) once per fresh SETUP
or ROUTER guest, passing the matching variant. Skip it for STA. Stop QEMU
with Ctrl-A then X before changing profiles.

```sh
gcc -Wall -Wextra -Werror tests/esp32/peer.c -o .local/peer
timeout 35 .local/peer SETUP
```

SETUP keeps a fragmented HTTP request open while DHCP and DNS run, then
checks that the completed response includes the new lease. It also checks
wrong-link silence and absence of forwarding.
ROUTER checks two clients using the same UDP source port, reversed replies,
TCP SYN and SYN-ACK translation including both checksums, expiration of an
unanswered SYN while retaining an answered mapping,
renewal, rebinding, expiry, offline DNS and stale mappings after reacquisition.

## C2 heap model in C3 QEMU

The C3 machine maps the same 400 KiB of instruction RAM with a DRAM alias
and separate RTC memory for both `-m 272K` and `-m 400K`. The
[guest reservation](esp32/main/budget.inc) excludes surplus RAM and RTC
heap **before allocation starts**. At app entry the guest checks the total
registered 8-bit heap against its budget and aborts on a mismatch.

The [budget calculation](esp32/main/budget.cmake) follows ESP-IDF 5.5.2
heap/port/esp32c2/memory_layout.c and the C2 bootloader linker script.
The initial region runs from the C2 map's aligned _heap_start to 0x3fcdcb70.
Another 10572 bytes up to the expected ROM reservation at 0x3fcdf4bc
become available after startup. The stress build keeps only the span to
the application linker limit at 0x3fcceb70 and reclaims nothing.

The defaults use the measured C2 builds above. For current results build
the corresponding C2 variant first. Use SETUP as a reference
for the guest-only router, which has no hardware build. For example, with
both SETUP builds configured, rerun the guest after each build below.

```sh
b=.local/c3SETUP
cmake -S platform/rtos/esp32 -B "$b" -DC2_MAP="$PWD/.local/c2SETUP/plug.map" -DGUEST_STRESS=OFF
ninja -C "$b" -j5
```

```sh
cmake -S platform/rtos/esp32 -B "$b" -DGUEST_STRESS=ON
ninja -C "$b" -j5
```

On a clean guest, read /hardware, verify all five gzip streams, subscribe to /events for 17 seconds
and start the matching peer if applicable. Turn on and cycle the mock relay.
During the subscription, read state 140 times at ten requests per second
and request /hardware every five seconds.

```sh
curl -fsS --max-time 3 --rate 10/s -o /dev/null -w '%{response_code}\n' 'http://127.0.0.1:18184/state#[1-140]'
```

The table records earlier multi-task builds in bytes. Low is the minimum free 8-bit heap observed by
ESP-IDF after the ready monitor started, sampled through the workload.
These are short OpenETH measurements. Wi-Fi driver allocations, DMA
capabilities, heap fragmentation over time and C2 ROM behavior can differ.

| Profile | Model heap | Model low | Stress heap | Stress low |
| --- | ---: | ---: | ---: | ---: |
| STA | 167260 | 92816 | 99344 | 23640 |
| SETUP | 167180 | 89348 | 99264 | 21276 |
| ROUTER | 167180 | 87908 | 99264 | 20524 |

All six runs returned 140 HTTP 200 responses each. The SSE stream showed
off, on, off and on. The SETUP and ROUTER peers passed under both limits.
