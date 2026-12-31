///|
/// A single exchange on a fresh connected socket. The adapter supplies
/// the upstream transaction ID and checks both socket endpoints. Neither
/// UDP datagrams nor TCP length prefixes are retained by the forwarder.
pub struct Attempt {
  generation : UInt64
  resolver : String
  tcp : Bool
  payload : Bytes
  deadline_ms : Int64
  priv query : Query
  priv downstream_tcp : Bool
}

///|
/// Ignore leaves a mismatched reply's live attempt pending. Check
/// current() before receiving again, using the original deadline.
pub(all) enum Step {
  Reply(Bytes)
  Send(Attempt)
  Ignore
}

///|
/// One upstream snapshot per served scope. All transitions are synchronous.
/// The transport owns cancellation, connects, framing and deadline waits.
struct Forwarder {
  mut resolver : String?
  mut alternate : String?
  mut totals : Stats
  mut now : Int64
  timeout_ms : Int64
  inflight : Int32
  capacity : Int32
  active : Array[Attempt]
  cache : Array[CacheItem]
}

///|
/// Inject the validated resolver from the active WAN and monotonic
/// milliseconds at each transition. The cache holds at most 256 messages
/// of up to 4096 bytes plus their checked TTL offsets.
pub fn Forwarder::new(
  resolver : String?,
  capacity : Int32,
  inflight : Int32,
  timeout_ms : Int64,
  alternate? : String,
) -> Forwarder? {
  guard capacity is (1..<=256) &&
    inflight is (1..<=64) &&
    timeout_ms is (1L..<=30000L) &&
    (alternate is None || (resolver is Some(_) && resolver != alternate)) else {
    return None
  }
  Some({
    resolver,
    alternate,
    totals: Stats::initial(resolver is Some(_)),
    now: 0L,
    timeout_ms,
    inflight,
    capacity,
    active: [],
    cache: [],
  })
}

///|
/// Also fence rollbacks to the same address. Discard pending replies
/// before the adapter installs any replacement sockets.
pub fn Forwarder::replace(
  self : Forwarder,
  resolver : String?,
  alternate? : String,
) -> Unit {
  self.totals = {
    ..self.totals,
    generation: self.generation() + 1UL,
    has_resolver: resolver is Some(_),
    last_result: None,
    last_ms: None,
  }
  self.resolver = resolver
  self.alternate = if resolver is Some(_) && resolver != alternate {
    alternate
  } else {
    None
  }
  self.active.clear()
  self.cache.clear()
}

///|
/// Recheck immediately before delivering a reply after an async wait.
pub fn Forwarder::generation(self : Forwarder) -> UInt64 {
  self.totals.generation
}

///|
/// Matching by attempt identity also separates identical questions
/// received concurrently on distinct sockets, even if their IDs collide.
pub fn Forwarder::current(self : Forwarder, attempt : Attempt) -> Bool {
  self.generation() == attempt.generation &&
  self.active.any(other => physical_equal(other, attempt))
}

///|
pub fn Forwarder::cancel(self : Forwarder, attempt : Attempt) -> Unit {
  self.active.retain(other => !physical_equal(other, attempt))
}

///|
fn Forwarder::advance(self : Forwarder, now : Int64) -> Bool {
  guard @rules.can_advance(self.now, now, self.timeout_ms) else { return false }
  self.now = now
  true
}

///|
/// Call after local processing. A full flight table does not block local
/// responses or cache hits. The adapter must close each Send with receive,
/// timeout or cancel, including on cancellation and early transport errors.
pub fn Forwarder::begin(
  self : Forwarder,
  query : Query,
  tcp : Bool,
  xid : Int32,
  now : Int64,
) -> Step {
  self.totals = { ..self.totals, queries: self.totals.queries + 1UL, }
  guard self.advance(now) && xid is (0..<=65535) else {
    return Reply(query.error(2))
  }
  if self.cached(query, tcp, now) is Some(answer) {
    return Reply(answer)
  }
  guard self.resolver is Some(resolver) else { return Reply(query.error(2)) }
  guard @rules.can_start(self.active.length(), self.inflight) else {
    self.totals = {
      ..self.totals,
      capacity_rejections: self.totals.capacity_rejections + 1UL,
    }
    return Reply(query.error(2))
  }
  let out = query.packet.to_fixedarray()
  out[0] = (xid >> 8).to_byte()
  out[1] = xid.to_byte()
  if query.edns {
    // Advertise no more than this leg can receive. Preserve all options.
    out[query.question_end + 3] = (query.udp_size >> 8).to_byte()
    out[query.question_end + 4] = query.udp_size.to_byte()
  }
  let attempt : Attempt = {
    generation: self.generation(),
    resolver,
    tcp: tcp || query.packet.length() > MAX_UDP,
    payload: Bytes::from_array(out[:]),
    deadline_ms: now + self.timeout_ms,
    query,
    downstream_tcp: tcp,
  }
  self.active.push(attempt)
  Send(attempt)
}

///|
/// Retire one live attempt and reuse its slot. A question can visit each
/// distinct endpoint once, plus a single UDP-to-TCP retry per endpoint.
/// RFC 9520 §§3.1–3.2: delay failure caching until all choices fail.
fn Forwarder::finish(
  self : Forwarder,
  attempt : Attempt,
  result : UpstreamResult,
  now : Int64,
  retryable~ : Bool,
) -> Attempt? {
  self.cancel(attempt)
  let alternate = self.alternate == Some(attempt.resolver)
  if retryable && !alternate && self.alternate is Some(resolver) {
    let next = {
      ..attempt,
      resolver,
      tcp: attempt.downstream_tcp || attempt.payload.length() > MAX_UDP,
      deadline_ms: now + self.timeout_ms,
    }
    self.active.push(next)
    self.observe(result, now, alternate~, retry=true)
    return Some(next)
  }
  self.observe(result, now, alternate~, retry=false)
  None
}

///|
fn Forwarder::failed_exchange(
  self : Forwarder,
  attempt : Attempt,
  now : Int64,
  result : UpstreamResult,
) -> Step {
  guard self.current(attempt) else { return Ignore }
  guard self.advance(now) else {
    self.cancel(attempt)
    return Reply(attempt.query.error(2))
  }
  if self.finish(attempt, result, now, retryable=true) is Some(next) {
    return Send(next)
  }
  self.failed(attempt.query, 2, now)
  Reply(attempt.query.error(2))
}

///|
/// End a timed out exchange. A superseded timeout cannot affect the
/// replacement resolver's cache or observations.
pub fn Forwarder::timeout(
  self : Forwarder,
  attempt : Attempt,
  now : Int64,
) -> Step {
  self.failed_exchange(attempt, now, Timeout)
}

///|
/// A transport error can require failover before the deadline. It is not
/// a server-sent SERVFAIL or a timeout.
pub fn Forwarder::unavailable(
  self : Forwarder,
  attempt : Attempt,
  now : Int64,
) -> Step {
  self.failed_exchange(attempt, now, OtherFailure)
}

///|
/// A matched UDP TC permits one TCP attempt. Never cache or send the
/// incomplete datagram and never retry TCP recursively.
pub fn Forwarder::receive(
  self : Forwarder,
  attempt : Attempt,
  payload : BytesView,
  now : Int64,
) -> Step {
  let admitted = self.current(attempt) && self.advance(now)
  match @rules.reception(admitted, now, attempt.deadline_ms) {
    Ignore => return Ignore
    Timeout => return self.timeout(attempt, now)
    Inspect => ()
  }
  let query = attempt.query
  let xid = get16(attempt.payload[:], 0)
  match check_response(query, xid, payload) {
    None => Ignore
    Some(Truncated) if attempt.tcp => self.unavailable(attempt, now)
    Some(Truncated) => {
      self.cancel(attempt)
      let retry = { ..attempt, tcp: true, deadline_ms: now + self.timeout_ms, }
      self.active.push(retry)
      Send(retry)
    }
    Some(Complete(checked)) => {
      let result : UpstreamResult = match checked.rcode {
        0 | 3 => Answer
        2 => Servfail
        5 => Refused
        _ => OtherFailure
      }
      if self.finish(
          attempt,
          result,
          now,
          retryable=checked.rcode is (1 | 2 | 5),
        )
        is Some(next) {
        return Send(next)
      }
      self.remember(query, checked, now)
      Reply(
        query.downstream(
          checked.packet,
          tcp=attempt.downstream_tcp,
          has_opt=checked.has_opt,
        ),
      )
    }
  }
}

///|
/// Inspect without advancing the clock. Only membership of this exact
/// object authorizes a wait, even after a resolver generation wraps.
pub fn Forwarder::remaining_ms(
  self : Forwarder,
  attempt : Attempt,
  now : Int64,
) -> Int64? {
  @rules.wait_ms(
    self.generation(),
    attempt.generation,
    self.active.any(other => physical_equal(other, attempt)),
    self.now,
    now,
    attempt.deadline_ms,
  )
}

///|
/// Private upstream endpoints for the worker's control reply only.
pub fn Forwarder::upstreams(self : Forwarder) -> (String?, String?) {
  (self.resolver, self.alternate)
}
