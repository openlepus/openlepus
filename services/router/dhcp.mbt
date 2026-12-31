///|
fn native_dhcp() -> Bool {
  live.leases.native
}

///|
/// Read capacity from the same atomic publication as the leases. Unknown
/// records must not be mistaken for an empty, healthy address pool.
fn pool_summary(fields : Array[StringView]) -> @model.PoolOccupancy raise {
  fn count(s : StringView) -> Int32 raise {
    let n = @string.parse_int(s, radix=10)
    guard n >= 0 && n.to_string() == s.to_owned() else {
      fail("invalid DHCP count")
    }
    n
  }
  guard fields is ["#pool", a, b, c, d, e, f] else {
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
    _ if data.has_prefix("ready ") &&
      @roles.Layout::read() == Some(NativeDhcp) &&
      self.lease_owner() is Some(owner) &&
      recovered_binding(data, owner) is Some(_) => Ready
    _ => Invalid
  }
}

///|
fn dhcp_status(
  storage : @model.LeaseStorage,
  pool : @model.PoolOccupancy?,
) -> @model.DhcpStatus {
  match (storage, pool) {
    (Ready | ReadOnly, None) => { storage: Invalid, pool: None, }
    (Ready | ReadOnly as storage, Some(_)) => { storage, pool, }
    (storage, _) => { storage, pool: None, }
  }
}

///|
/// The supervised worker has no pool in argv. Bind its volatile readiness
/// report to the instance that actually recovered the lease store.
#derive(ToJson, FromJson)
priv struct RecoveredPool {
  owner : Owner
  interface : String
  address : String
  mask : String
  first : String
  last : String
}

///|
pub async fn recovered_pool(
  interface~ : String,
  address~ : String,
  mask~ : String,
  first~ : String,
  last~ : String,
) -> String {
  guard owner_of(@fs.read_text("/proc/self/stat")) is Some(owner) else {
    fail("missing DHCP owner")
  }
  let report : RecoveredPool = { owner, interface, address, mask, first, last, }
  "ready " + @json.to_json(report).stringify()
}

///|
fn recovered_binding(data : String, owner : Owner) -> RecoveredPool? {
  guard data.has_prefix("ready ") &&
    data.has_suffix("\n") &&
    data.length() <= 512 else {
    return None
  }
  let pool : RecoveredPool = @json.from_json(
    @json.parse(data[6:].to_owned(), reject_duplicate_keys=true),
  ) catch {
    _ => return None
  }
  guard pool.owner == owner && pool.interface == "eth0" else { return None }
  Some(pool)
}
