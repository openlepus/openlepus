///|
#borrow(client_path, remote)
extern "C" fn radio_connect(client_path : Bytes, remote : Bytes) -> Int32 = "openlepus_radio_connect"

///|
#borrow(path)
extern "C" fn radio_inode(path : Bytes) -> UInt64 = "openlepus_radio_inode"

///|
fn check_radio_endpoint(path : Bytes, original : UInt64) -> Unit raise {
  guard original != 0UL && radio_inode(path) == original else {
    fail("radio endpoint changed")
  }
}

///|
#borrow(path)
extern "C" fn radio_unlink(path : Bytes) -> Int32 = "unlink"

///|
fn radio_fd(fd : Int32) -> @types.Fd = "%identity"

///|
priv enum RadioQuery {
  ApStatus
  Stations
  StationStatus
  Networks
}

///|
/// A connected socket belongs to one bounded query. A new daemon cannot
/// answer on its predecessor's socket. Validate ownership before use.
async fn radio_query(query : RadioQuery) -> String {
  let (daemon, remote) = match query {
    ApStatus | Stations => (access_point, "/run/wifi/ap/wlan0")
    StationStatus | Networks => (station_client, "/run/wifi/sta/wlan1")
  }
  @async.with_timeout(1000, () => {
    // Each launch writes a fresh PID record. Fence the exchange with its
    // timestamp and check the live command once, before accepting the reply.
    guard @env.rand(16) is Some(id) && id.length() == 16 else {
      fail("radio query entropy unavailable")
    }
    let stamp = @linux.runtime_ctime(daemon.pidfile())
    let client_path = @utf8.encode(
      "/run/wifi/query-" + @hex.encode(id) + "\u0000",
    )
    let endpoint = @utf8.encode(remote + "\u0000")
    let original = radio_inode(endpoint)
    guard original != 0UL else { fail("radio control unavailable") }
    let fd = radio_connect(client_path, endpoint)
    guard fd >= 0 else { fail("radio control unavailable") }
    defer ignore(radio_unlink(client_path))
    let socket = @raw_fd.RawFd(radio_fd(fd))
    defer socket.close()
    let buffer = FixedArray::make(4097, b'\x00')
    async fn ask(command : String) -> String {
      let bytes = @utf8.encode(command)
      guard socket.write_once(bytes[:]) == bytes.length() else {
        fail("short radio command")
      }
      let n = socket.read_into_once(buffer.mut_view())
      guard n < buffer.length() else { fail("oversized radio reply") }
      let text = @utf8.decode(Bytes::from_array(buffer[:n])[:])
      guard !text.contains("\u0000") &&
        !text.has_prefix("FAIL") &&
        !text.has_prefix("UNKNOWN COMMAND") else {
        fail("invalid radio reply")
      }
      text
    }
    let result = match query {
      ApStatus | StationStatus => ask("STATUS")
      Networks => ask("LIST_NETWORKS")
      Stations => station_records(ask)
    }
    guard daemon.pid() is Some(_) &&
      @linux.runtime_ctime(daemon.pidfile()) == stamp else {
      fail("radio owner changed")
    }
    check_radio_endpoint(endpoint, original)
    result
  })
}

///|
/// Only a zero-length datagram ends a complete station walk.
async fn station_records(ask : async (String) -> String) -> String {
  let records = []
  let seen = []
  let mut command = "STA-FIRST"
  for ;; {
    let row = ask(command)
    if row.is_empty() {
      break
    }
    guard seen.length() < 64 &&
      row.split_once("\n") is Some((address, _)) &&
      @model.mac_address(address.to_owned()) is Some(mac) &&
      !seen.contains(mac) &&
      associated(row, single=true) is Some(_) else {
      fail("invalid station list")
    }
    seen.push(mac)
    records.push(row)
    command = "STA-NEXT " + mac
  }
  records.join("\n")
}
