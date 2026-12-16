# DHCPv4 and DNS reference cases

Use these cases to compare one LAN service at a time. **Must** and **should** reflect the linked specification. **Policy** identifies an OpenLepus choice. The tables describe tests to run. Except for the observations below, differences from dnsmasq are unmeasured.

## Evidence and fixtures

- **Linux.** The default [configuration](../apps/network/dns.mbt) uses [dnsmasq 2.91-r1](../platform/linux/lab.sha256) for both roles on each subnet. It gives one-hour leases and advertises the LAN interface for routing and DNS. The [independent client](../apps/network/peers.mbt) runs `udhcpc -q` and exits on binding. Reacquisition in the [routing suite](../tests/e2e/routing.test.mjs) leaves LAN renewal and rebinding untested. Keep a second client running through expiry.
- **Shared tests.** Replay synthetic packets with an injected clock and bounded storage. Repeat applicable cases between isolated ARM64 guests. Record the responding instance, packets at each peer, elapsed time, lease or cache state and upstream query count. Compare both dnsmasq roles, each replacement alone and both replacements together. Keep one owner per role and subnet.
- **UEFI.** The [current Web Rescue test](../tests/e2e/rescue.test.mjs) uses a fixed address. The [firmware stack](../platform/efi/port/lwipopts.h) disables UDP. For live tests, boot Web Rescue without a disk and again with damaged disposable media. Attach a separate client by virtual Ethernet with no emulator DHCP or DNS. Use only volatile state on the recovery interface. Exclude Linux startup, hosts files and competing responders.

### Observed differences

The [independent wire test](../tests/e2e/service-client.mjs) uses the wired LAN's QEMU Unix stream. It requests a lease, checks the server, address, mask and option order, then sends DNS questions from that address. No user network participates. On [the reference image](https://github.com/openlepus/openlepus/pull/86), the one-hour lease included renewal at 1,800 seconds and rebinding at 3,150 seconds. The local TXT answer identified the wired listener.

| Case | Pinned dnsmasq | Required result for the MoonBit implementation |
| --- | --- | --- |
| Option 61 in DISCOVER and REQUEST | No identifier in OFFER or ACK for either a type 1 hardware identifier or a type 255 identifier. Both cases explicitly request option 61. | Echo the exact value in each reply, including NAK when applicable, under [RFC 6842 §3](https://www.rfc-editor.org/rfc/rfc6842.html#section-3). |
| Equivalent identifier split across options, file and sname | NAK on renewal with the unsplit identifier. ACK when the original fragments were repeated. | [Reassemble in wire order](https://www.rfc-editor.org/rfc/rfc3396.html#section-7) before matching the opaque identifier. The original and unsplit forms renew the same lease. |
| Eight-second request with four occupied addresses | Granted 120 seconds. The address stayed unavailable after nine seconds. | Grant eight seconds and make the expired address available. The duration is a pool policy. |
| DECLINE with no other free address | Immediately offered the same address to a different client in this fixture. | Quarantine the reported conflict under [RFC 2131 §4.3.3](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.3.3). The ten-minute interval is a local policy. |
| Unknown client requesting a different subnet | Silent in the non-authoritative configuration. | Broadcast a NAK for the wrong subnet. Remain silent for an unknown INIT-REBOOT client on the correct link. |
| A single QUERY with two questions | REFUSED (5) for TXT and A at the local readiness name. | FORMERR (1) under [RFC 9619 §4](https://www.rfc-editor.org/rfc/rfc9619.html#section-4). Two separate requests remain independent. |

## Directly attached DHCPv4 clients

| Fixture | Expected observation and reference |
| --- | --- |
| Acquire and select | Send DISCOVER, accept an OFFER and REQUEST its address with options 50 and 54. Match the ACK to the transaction, server and subnet. Select a different server and expect no ACK from this one. [RFC 2131 §§4.3.1–2](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.3.1) |
| Deliver replies | With no relay or current address, set the broadcast flag, then clear it. Check broadcast, then unicast to the offered address and client hardware when possible. With a current address, send ACK there. Broadcast a local NAK. [RFC 2131 §4.1](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.1) |
| Identify the client | Try [type 255](https://www.rfc-editor.org/rfc/rfc4361.html#section-6.1) with interface and device identifiers, type 1 with a hardware address, and no option 61. Updated clients must consistently supply an identifier. Servers must [use it when supplied](https://www.rfc-editor.org/rfc/rfc4361.html#section-6.3) and still [fall back to `chaddr` for legacy clients](https://www.rfc-editor.org/rfc/rfc4361.html#section-6.4) under RFC 4361. Try two identifiers sharing a hardware address. Test the exception for administrator-defined fixed assignments separately. |
| Echo option 61 | OFFER, ACK and NAK must echo the supplied value unchanged and omit it when absent. A client must silently discard a mismatched echo. [RFC 6842 §3](https://www.rfc-editor.org/rfc/rfc6842.html#section-3) updates RFC 2131. |
| Request options | Vary list 55. Decode mask 1 before router 3 when both appear, DNS 6, lease 51, message 53, server 54 and optional timers 58 and 59. Policy excludes unavailable gateways and resolvers in Rescue. [RFC 2132 §§3.3–8](https://www.rfc-editor.org/rfc/rfc2132.html#section-3.3), [§9](https://www.rfc-editor.org/rfc/rfc2132.html#section-9) |
| Split values | Enable overload 52. Join repeated fragments in options, `file`, then `sname` order before decoding. Policy tests unknown options and invalid lengths without corrupting leases. [RFC 3396 §§5–7](https://www.rfc-editor.org/rfc/rfc3396.html#section-5) |
| Return after restart | In INIT-REBOOT request the previous address without a server identifier. Accept a valid known binding. On the correct subnet with no client record, the server must remain silent. For a wrong network it should NAK. [RFC 2131 §3.2](https://www.rfc-editor.org/rfc/rfc2131.html#section-3.2), [§4.3.2](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.3.2) |
| Renew, rebind and expire | Without explicit timers expect unicast renewal near 50% and broadcast rebinding near 87.5% of the lease. Check `ciaddr`, absence of 50 and 54, and extension on ACK. Withhold replies through expiry and verify address use stops. [RFC 2131 §4.4.5](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.4.5) |
| Conflict, release and inform | Separate [client probing](https://www.rfc-editor.org/rfc/rfc5227.html#section-2.1) from DECLINE, which must make the address unavailable. RELEASE frees a binding. INFORM gets an ACK at `ciaddr` without allocation or lease time and should leave `yiaddr` empty. [RFC 2131 §§4.3.3–5](https://www.rfc-editor.org/rfc/rfc2131.html#section-4.3.3) |

**Policy.** Race two clients and a retransmission for one address. Observe exhaustion without duplicate grants. Repeat during replacement and pool rollback. On Linux, reboot with a reservation collision, interrupted lease data and uncertain time. Reuse only verified bindings. Rescue never imports or saves Linux leases. Relay service and classless routes are outside this profile.

## DNS forwarding and local answers

| Fixture | Expected observation and reference |
| --- | --- |
| Offline names | Query `ready.openlepus.test` for the subnet TXT marker. Count zero upstream queries. This checks only local DNS. Keep `origin.test` confined to the lab. Test an unknown name separately. [RFC 6761 §6.2](https://www.rfc-editor.org/rfc/rfc6761.html#section-6.2) |
| Messages and matching | Replay compressed names, an alias, an unknown record type and a truncated label. Reject replies with mismatched addresses, destination port, transaction, name, class or type. [RFC 1034 §4.3.2](https://www.rfc-editor.org/rfc/rfc1034.html#section-4.3.2), [RFC 1035 §4.1](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.1), [RFC 5452 §9.1](https://www.rfc-editor.org/rfc/rfc5452.html#section-9.1). Check flag and record transparency against [RFC 5625 §§3–4](https://www.rfc-editor.org/rfc/rfc5625.html#section-3) proxy guidance. |
| Question count | Send two questions in one standard QUERY. The responder must return FORMERR. This rule does not cover zero questions. [RFC 9619 §4](https://www.rfc-editor.org/rfc/rfc9619.html#section-4) updates RFC 1035. |
| Parallel questions | Send A and AAAA separately for [the WAN fixture](testing.md#verify-wan-lease-recovery). Require A plus AAAA NOERROR with no requested data (NODATA) and a successful transfer. Returning REFUSED for AAAA previously broke the client lookup despite an A answer. Test that path separately and preserve the distinction. |
| EDNS | Compare no OPT record, advertised sizes 128 and 1232, duplicate OPT and unsupported version. Check a 512-byte default and floor, FORMERR on duplicates and BADVERS at an EDNS endpoint. Never cache OPT. [RFC 6891 §6](https://www.rfc-editor.org/rfc/rfc6891.html#section-6) |
| Transport | Force upstream UDP truncation and verify a complete TCP retry. Independently exceed the client limit, check the truncation bit and retry over TCP. Exercise direct TCP and split two-byte length prefixes. Never cache partial answers. [RFC 1035 §4.2](https://www.rfc-editor.org/rfc/rfc1035.html#section-4.2), [RFC 2181 §9](https://www.rfc-editor.org/rfc/rfc2181.html#section-9), [RFC 7766 §5](https://www.rfc-editor.org/rfc/rfc7766.html#section-5) |
| Positive cache | Advance time through a 10-second lifetime. Observe decreasing time to live (TTL) on hits and a new upstream query at expiry. Test zero and a set high bit, which should be treated as zero. [RFC 2181 §8](https://www.rfc-editor.org/rfc/rfc2181.html#section-8) |
| Negative answers | For one name and class, NXDOMAIN covers both types. NODATA covers only the queried type. Swap the authoritative start of authority (SOA) TTL and MINIMUM between 5 and 30 seconds. Return the aged SOA on hits and expire at 5 seconds. Without SOA, negative answers should not be cached. [RFC 2308 §2](https://www.rfc-editor.org/rfc/rfc2308.html#section-2), [§§5–6](https://www.rfc-editor.org/rfc/rfc2308.html#section-5) |
| Resolution failures | Inject timeouts and SERVFAIL. Limit attempts to three per query, server address and transport. Try an eligible alternate. If resolution fails, cache the failure independently of SOA for 1–300 seconds. Suppress matching upstream queries until expiry, then prove recovery. Never invent NXDOMAIN. Document matching keys and backoff. [RFC 9520 §§3.1–2](https://www.rfc-editor.org/rfc/rfc9520.html#section-3.1) updates RFC 2308. |

**Policy.** Repeat with a full cache, a slow peer and a changed [WAN resolver](control-plane.md#wan-leases). Reject late answers and invalidate obsolete entries on replacement or rollback. Rebuild names after missed lease events. Test case, invalid labels, collisions, rename, release, expiry and reassignment against both DHCP providers. Treat [option 12](https://www.rfc-editor.org/rfc/rfc2132.html#section-3.14) as input only. Before adopting `home.arpa`, test local scope and the delegation signer query exception with DNSSEC OK set under [RFC 8375 §§3–4](https://www.rfc-editor.org/rfc/rfc8375.html#section-4). Iterative resolution, DNSSEC validation and encrypted transports are deferred.

**Rescue acceptance.** Check a real lease, offline recovery name and page, and a fresh diagnostic event. Repeat with renewals and queries during a scan or provisioned upload. Check direct address fallback on exhaustion or failure, interface loss, reboot and handoff to Linux. Report unsupported transports and resource limits. Claim forwarding only after a separate controlled upstream test.

## Transport constraints

The [pinned core library](development.md#moonbit-nightly) includes MoonBit Async under Apache-2.0. The ARM64 Linux [DNS check](../apps/network/dns_probe.mbt) uses connected UDP and closes the socket on return or cancellation. A DNS listener can use `UdpServer.recv_into` with a bounded buffer and `send` before releasing it. Copy any data retained across receives. For TCP, bound the two-byte length before reading a complete frame and limit active streams and outstanding requests. A connected UDP check alone leaves TCP fallback, overload and cancellation under sustained demand unverified.

The same core exposes a Linux socket descriptor but its datagram API supplies the peer address without the receiving interface. It does not expose DHCP broadcast selection. Keep device binding, delivery to unconfigured clients and broadcast handling in the Linux DHCP transport. Bind each worker to its intended subnet. The lease engine operates on the request, selected scope, clock and lease store without owning any socket.

The freestanding build uses [lwIP at the pinned revision](../tools/rescue.sh) under a [three-clause BSD license](https://github.com/lwip-tcpip/lwip/blob/77dcd25a72509eb83f72b033d219b1d40cd8eb95/COPYING). A raw UDP callback must copy the peer and bounded payload, free the received packet buffer exactly once and return to the HTTP pump. Keep DHCP state and local DNS independent of Linux Async. An upstream resolver, LAN forwarding and durable leases have no place in the offline profile.

## Standalone codec probes

Using [revision 2b32b0c](https://github.com/openlepus/openlepus/tree/2b32b0c), Moon CLI `0.1.20261215` and compiler and core `1.0.0-rc2+5c9cb3262-nightly`, both external dependencies passed release LLVM probes with warnings denied on x86-64 Linux, static ARM64 musl Linux and ARM64 EFI. Both ARM64 runs used QEMU 10.0.13 with networking disabled.

| Registry archive | Upstream LLVM tests on x86-64 | Synthetic round trip | EFI file / peak tracked heap |
| --- | --- | --- | --- |
| [moondhcp 0.2.2](https://download.mooncakes.io/user/biefeng-cpu/moondhcp/0.2.2.zip), MIT | 25/25 in `src` and `server` | Parse, encode and parse a broadcast Ethernet DISCOVER. Verify transaction `0x12345678`, type and option 61 containing type 1 and `02:00:00:00:00:11`. | 39,936 / 1,195 bytes |
| [moondns 0.0.1](https://download.mooncakes.io/user/moonbitstack/moondns/0.0.1.zip), Apache-2.0 | 3/3 in `src` with standard warnings | Decode and re-encode a recursive Internet A query for `rescue.test`, identifier `0x1234`. Compare name, bytes, TCP frame size and payload. | 52,224 / 982 bytes |

Build one executable per vector using unchanged registry modules. Boot the [cross-built static binaries](../tools/arm64.mbtx) in a disposable initramfs. Link each ARM64 COFF object using the [EFI probe runtime](../tools/rescue-probe.sh) and boot in EDK II. Check the result and zero live tracked bytes on return. File sizes include the runtime. They do not measure incremental firmware size or service memory.

Source review found a hardware-address allocator without lease expiry and separate option fragments in moondhcp. The DNS codec leaves forwarding and cache policy to its caller. Staging the entire DNS dependency tree as local workspace members failed strict compilation on 18 moonip diagnostics. Neither probe exercised live traffic, the running Web Rescue service or hardware.
