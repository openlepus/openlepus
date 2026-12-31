///|
fn ipv4(value : StringView) -> UInt32 raise {
  let fields = value.split(".").to_array()
  guard fields.length() == 4 else { fail("expected IPv4 address") }
  let mut ip = 0U
  for part in fields {
    let octet = @string.parse_uint(part, radix=10)
    guard octet <= 255U && octet.to_string() == part.to_owned() else {
      fail("invalid IPv4 address")
    }
    ip = (ip << 8) | octet
  }
  ip
}

///|
fn dotted(ip : UInt32) -> String {
  "\{ip >> 24}.\{(ip >> 16) & 255U}.\{(ip >> 8) & 255U}.\{ip & 255U}"
}

///|
fn label(host : Bytes?) -> String {
  guard host is Some(bytes) else { return "*" }
  let name = @utf8.decode_lossy(bytes)
  if name.is_empty() ||
    !name
    .iter()
    .all(c => c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '-' | '.' | '_')) {
    "*"
  } else {
    name
  }
}

///|
/// Publish one atomic /run file. Four display columns stay compatible with
/// the router's lease reader. Keep the original identifiers and raw names
/// in the archive only. Column seven carries the boot deadline. Declined and
/// previously assigned addresses stay protected without extra clients.
fn table(snapshot : @dhcp.Snapshot, now : UInt64, epoch : UInt64) -> String {
  let buf = StringBuilder()
  let { offered, bound, declined, held, available, total, } = snapshot.counts
  buf.write_string(
    "#pool \{offered} \{bound} \{declined} \{held} \{available} \{total}\n",
  )
  for row in snapshot.leases {
    let mac = Array::makei(6, i => @hex.encode(row.chaddr[i:i + 1])).join(":")
    let address = dotted(row.address)
    let expiry = epoch + (row.expires_at - now)
    let name = label(row.hostname)
    buf.write_string(
      "\{expiry} \{mac} \{address} \{name} * * \{row.expires_at}\n",
    )
  }
  for row in snapshot.conflicts {
    buf.write_string("#declined \{dotted(row.address)} \{row.expires_at}\n")
  }
  for row in snapshot.holds {
    buf.write_string("#held \{dotted(row.address)} \{row.expires_at}\n")
  }
  buf.to_string()
}

///|
fn Authority::report_table(
  self : Authority,
  snapshot : @dhcp.Snapshot,
  now : UInt64,
) -> String raise {
  guard snapshot.scope == self.scope else { fail("unexpected DHCP scope") }
  table(snapshot, now, @env.now() / 1000UL)
}

///|
/// The volatile table is an observation, never an input to recovery.
/// Fail closed on an untrusted or uncertain disk instead of publishing
/// an empty lease list that could authorize a conflicting address.
async fn Recovery::publish(
  self : Recovery,
  owner : Authority,
  root : String,
  now : UInt64,
) -> Unit {
  let (status, contents) = match self {
    Loading => ("loading", "#invalid\n")
    Ready(engine) => {
      let snapshot = engine.snapshot().unwrap()
      let status = if @roles.supervised_dhcp() is Some(_) {
        guard @env.get_env_var("OPENLEPUS_LAN") is Some(interface) else {
          fail("missing supervised LAN")
        }
        let pool = snapshot.pool
        @router.recovered_pool(
          interface~,
          address=dotted(pool.network.server_id),
          mask=dotted(pool.network.mask),
          first=dotted(pool.first),
          last=dotted(pool.last),
        )
      } else {
        "ready"
      }
      (status, owner.report_table(snapshot, now))
    }
    ReadOnly(engine) =>
      ("readonly", owner.report_table(engine.snapshot().unwrap(), now))
    Invalid => ("invalid", "#invalid\n")
    Failed => ("failed", "#invalid\n")
  }
  @runtime.replace(root + "/" + owner.leases, contents)
  @runtime.replace(root + "/" + owner.service + ".storage", status + "\n")
}

///|
/// A read-only owner never receives DHCP packets. Advance the table only
/// at a deadline, including its guard second, and stop waking when empty.
async fn observe_expiry(
  owner : Authority,
  engine : @dhcp.Engine,
  root : String,
  now : UInt64,
) -> Int32? {
  let changed = engine.tick(now)
  let state = engine.snapshot().unwrap()
  if changed {
    @runtime.replace(root + "/" + owner.leases, owner.report_table(state, now))
  }
  if state.leases.is_empty() &&
    state.conflicts.is_empty() &&
    state.holds.is_empty() {
    return None
  }
  let mut next = now + 3600UL
  for lease in state.leases {
    next = next.min(lease.expires_at)
  }
  for row in state.conflicts {
    next = next.min(row.expires_at)
  }
  for row in state.holds {
    next = next.min(row.expires_at)
  }
  Some((next - now + 1UL).to_int() * 1000)
}

///|
/// Only a confirmed durable write can publish a new table and permit an
/// ACK. A failed commit freezes allocation for this worker's lifetime.
async fn Volume::checkpoint(
  self : Volume,
  root : String,
  previous : @dhcp.Snapshot,
  next : @dhcp.Snapshot,
  now : UInt64,
) -> Bool {
  let before = previous.scope == self.owner.scope
  let after = next.scope == self.owner.scope
  // Offers affect availability but are never restored after a restart.
  let phase = @rules.checkpoint(
    before,
    after,
    before && after && table_changed(previous, next),
    previous.counts != next.counts,
  )
  try {
    for pending = phase {
      match pending {
        Blocked => return false
        Ready => return true
        Save => {
          self.commit(next, now)
          continue @rules.complete(pending, Synced)
        }
        Report => {
          @runtime.replace(
            root + "/" + self.owner.leases,
            self.owner.report_table(next, now),
          )
          continue @rules.complete(pending, Reported)
        }
      }
    }
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => {
      Recovery::Failed.publish(self.owner, root, now)
      false
    }
  }
}
