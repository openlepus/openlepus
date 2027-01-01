///|
fn namespace_number(fd : @types.Fd) -> Int32 = "%identity"

///|
/// Resolve the kernel-assigned family ID on a private generic netlink
/// socket. A single GETFAMILY response is sufficient, without an ACK.
async fn wifi_family() -> Int32 {
  let fd = open_socket(protocol=16)
  guard fd >= 0 else { fail("generic netlink unavailable") }
  defer ignore(@linux.close_fd(fd))
  let query = @genl.family_request("nl80211", 1U)
  let bytes = @wire.encode({ ..query, header: { ..query.header, flags: 1, }, })
  guard send(fd, bytes, bytes.length()) == 0 else {
    fail("nl80211 lookup failed")
  }
  let buffer = FixedArray::make(65536, b'\x00')
  let meta : FixedArray[Int32] = [0, 0]
  @async.with_timeout(1000, () => {
    for ;; {
      let n = receive(fd, buffer, buffer.length(), meta)
      if n == -11 {
        @async.sleep(5)
        continue
      }
      guard n > 0 &&
        meta[0] == 1 &&
        meta[1] == 0 &&
        @wire.decode(Bytes::from_array(buffer[:n])) is [reply] &&
        reply.header.sequence == query.header.sequence &&
        reply.header.kind == query.header.kind else {
        fail("invalid nl80211 response")
      }
      let family = @genl.decode_family(reply)
      guard family.name == "nl80211" && family.id > 16 else {
        fail("wrong nl80211 family")
      }
      break family.id
    }
  })
}

///|
/// Only the simulated station radio moves. Pin the existing namespace
/// until the kernel acknowledges NL80211_CMD_SET_WIPHY_NETNS.
pub async fn move_station_radio() -> Unit {
  let ns = @fs.open("/run/netns/station", mode=ReadOnly)
  defer ns.close()
  let index = @fs.read_text("/sys/class/net/wlan1/phy80211/index").trim()
  guard index == "1" else { fail("unexpected station radio") }
  let family = wifi_family()
  let fd = open_socket(protocol=16)
  guard fd >= 0 else { fail("generic netlink unavailable") }
  defer ignore(@linux.close_fd(fd))
  let handle = FixedArray::make(4, b'\x00')
  @wire.write_u32(handle, 0, namespace_number(ns.fd()).reinterpret_as_uint())
  let request : @wire.Message = {
    header: { kind: family, flags: 5, sequence: 2U, port: 0U, },
    payload: @genl.encode({
      command: 49,
      version: 0,
      reserved: 0,
      user_header: b"",
      attributes: [
        // NL80211_ATTR_WIPHY and NL80211_ATTR_NETNS_FD.
        { raw_kind: 1, payload: b"\x01\x00\x00\x00", },
        { raw_kind: 219, payload: Bytes::from_array(handle), },
      ],
    }),
  }
  guard mutate_with(fd, request, send, receive) is Applied else {
    fail("station radio move rejected")
  }
}
