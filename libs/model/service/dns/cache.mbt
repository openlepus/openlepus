///|
/// Only plain queries or empty EDNS profiles can reuse answer bytes.
/// For other profiles, a short-lived failure keeps only an option hash.
/// A hash collision can suppress a retry but can never select an answer.
#derive(Eq)
priv struct Profile {
  name : Bytes
  cls : Int32
  flags : Int32
  edns : Bool
  dnssec_ok : Bool
  udp_size : Int32
  option_hash : Int32?
}

///|
fn Query::profile(self : Query) -> Profile {
  let option_hash = if self.edns {
    let opt = self.packet[self.question_end:]
    if opt.length() == 11 && opt[5] == 0 && (get16(opt, 7) & 0x7fff) == 0 {
      None
    } else {
      Some(opt[5:].hash())
    }
  } else {
    None
  }
  {
    name: self.name,
    cls: self.qclass,
    flags: self.flags,
    edns: self.edns,
    dnssec_ok: self.dnssec_ok,
    udp_size: self.udp_size,
    option_hash,
  }
}

///|
priv enum Stored {
  Answer(Bytes, Array[Lifetime])
  FailureCode(Int32)
}

///|
priv struct CacheItem {
  profile : Profile
  qtype : Int32? // None only for a cacheable NXDOMAIN.
  value : Stored
  at : Int64
  seconds : Int32
}

///|
fn CacheItem::matches(
  self : CacheItem,
  profile : Profile,
  kind : Int32?,
) -> Bool {
  self.profile == profile &&
  (self.qtype is None || kind is None || self.qtype == kind)
}

///|
fn CacheItem::live(self : CacheItem, now : Int64) -> Bool {
  @rules.cache_live(now - self.at, self.seconds.to_int64())
}

///|
/// Lookup in least-to-most recently used order. Always age the original
/// lifetimes, never a previous caller's already aged copy.
fn Forwarder::cached(
  self : Forwarder,
  query : Query,
  tcp : Bool,
  now : Int64,
) -> Bytes? {
  let profile = query.profile()
  for i, entry in self.cache {
    if entry.live(now) && entry.matches(profile, Some(query.qtype)) {
      ignore(self.cache.remove(i))
      self.cache.push(entry)
      match entry.value {
        FailureCode(rcode) => return Some(query.error(rcode))
        Answer(packet, lifetimes) => {
          self.totals = {
            ..self.totals,
            cache_hits: self.totals.cache_hits + 1UL,
          }
          let elapsed = ((now - entry.at) / 1000L).to_int()
          let out = packet.to_fixedarray()
          for ttl in lifetimes {
            write_lifetime(out, ttl.offset, ttl.seconds - elapsed)
          }
          return Some(query.downstream(Bytes::from_array(out[:]), tcp~))
        }
      }
    }
  }
  None
}

///|
fn Forwarder::save(self : Forwarder, item : CacheItem) -> Unit {
  if @rules.evict(self.cache.length(), self.capacity) {
    let mut oldest = 0
    for i, entry in self.cache {
      if !entry.live(item.at) {
        oldest = i
        break
      }
    }
    ignore(self.cache.remove(oldest))
  }
  self.cache.push(item)
}

///|
/// RFC 9520 §3.2. Suppress repeated failures for 2, 4, 8, 16, then
/// 30 seconds. Backoff shares the cache bound and resets after an idle
/// minute. A parallel failure cannot overwrite a live answer or extend
/// an already cached failure.
fn Forwarder::failed(
  self : Forwarder,
  query : Query,
  rcode : Int32,
  now : Int64,
) -> Unit {
  let profile = query.profile()
  let qtype = Some(query.qtype)
  let mut seconds = 2
  for i, old in self.cache {
    if old.matches(profile, qtype) {
      if old.live(now) {
        return
      }
      if old.value is FailureCode(_) && now - old.at < 60000L {
        seconds = (old.seconds * 2).min(30)
      }
      ignore(self.cache.remove(i))
      break
    }
  }
  self.save({ profile, qtype, value: FailureCode(rcode), at: now, seconds, })
}

///|
fn Forwarder::remember(
  self : Forwarder,
  query : Query,
  checked : Validated,
  now : Int64,
) -> Unit {
  // A validated upstream FORMERR from the last eligible server is terminal.
  // Local parse errors never reach the forwarder.
  if checked.rcode is (1 | 2 | 5) {
    self.failed(query, checked.rcode, now)
    return
  }
  guard checked.rcode is (0 | 3) else { return }
  let profile = query.profile()
  let qtype = if checked.rcode == 3 && checked.cache_end > 0 {
    None
  } else {
    Some(query.qtype)
  }
  self.cache.retain(old => !old.matches(profile, qtype))
  guard profile.option_hash is None &&
    checked.cache_end > 0 &&
    !checked.lifetimes.is_empty() else {
    return
  }
  let out = checked.packet[:checked.cache_end].to_fixedarray()
  out[0] = 0
  out[1] = 0
  if checked.has_opt {
    let count = get16(checked.packet[:], 10) - 1
    out[10] = (count >> 8).to_byte()
    out[11] = count.to_byte()
  }
  // Keep the packet intact only while every included record is valid.
  let mut seconds = checked.lifetimes[0].seconds
  for ttl in checked.lifetimes {
    seconds = seconds.min(ttl.seconds)
  }
  self.save({
    profile,
    qtype,
    value: Answer(Bytes::from_array(out[:]), checked.lifetimes),
    at: now,
    seconds,
  })
}
