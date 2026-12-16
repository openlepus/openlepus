///|
fn native_dhcp() -> Bool {
  @env.get_env_var("OPENLEPUS_SERVICES") == Some("dhcp")
}

///|
/// Read capacity from the same atomic publication as the leases. Unknown
/// records must not be mistaken for an empty, healthy address pool.
fn pool_summary(line : String) -> @model.PoolOccupancy raise {
  fn count(s : StringView) -> Int32 raise {
    let n = @string.parse_int(s, radix=10)
    guard n >= 0 && n.to_string() == s.to_owned() else {
      fail("invalid DHCP count")
    }
    n
  }
  guard line.split(" ").to_array() is ["#pool", a, b, c, d, e, f] else {
    fail("invalid DHCP summary")
  }
  let result : @model.PoolOccupancy = {
    offered: count(a),
    bound: count(b),
    declined: count(c),
    held: count(d),
    available: count(e),
    total: count(f),
  }
  let { offered, bound, declined, held, available, total, } = result
  let mut remaining = total
  guard remaining > 0 else { fail("empty DHCP range") }
  for n in [offered, bound, declined, held, available] {
    guard n <= remaining else { fail("overfull DHCP range") }
    remaining -= n
  }
  result
}

///|
async fn State::lease_storage(self : State) -> @model.LeaseStorage {
  let data = @fs.read_text(self.path(LeaseStorage)) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return Invalid
  }
  match data {
    "loading\n" => Loading
    "ready\n" => Ready
    "readonly\n" => ReadOnly
    "failed\n" => Failed
    _ => Invalid
  }
}

///|
async fn State::dhcp_status(
  self : State,
  pool : @model.PoolOccupancy?,
) -> @model.DhcpStatus {
  match (self.lease_storage(), pool) {
    (Ready | ReadOnly, None) => { storage: Invalid, pool: None, }
    (Ready | ReadOnly as storage, Some(_)) => { storage, pool, }
    (storage, _) => { storage, pool: None, }
  }
}
