///|
fn local_peer(src : UInt32, ip : UInt32, mask : UInt32) -> Bool {
  @plug.station_peer(src, ip, mask)
}

///|
fn poll_network(output : Int32) -> Unit {
  wifi_poll(output, 2)
}

///|
fn service_stats() -> (Int32, Int32, Int32) {
  (0, 0, 0)
}

///|
fn lease_page() -> Bytes? {
  None
}
