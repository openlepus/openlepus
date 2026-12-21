///|
/// The host carries out these effects. Pass connection and timer IDs back
/// unchanged so callbacks left over from older sessions are harmless.
pub(all) enum Effect {
  Observe(Int32, String)
  NextBatch(Int32)
  Close
  SetTimer(Int32, Int32)
  Reselecting
  Changed(@model.Values?)
  History(@model.Journal?)
  Progress(@model.Maintenance)
}

///|
priv enum Phase {
  Idle
  Connected
  Retrying
}

///|
/// One subscription set and one connection, independent of the DOM.
struct Client {
  emit : (Effect) -> Unit
  parser : @sse.Parser
  mut batch_end : Bool
  mut buffered : Int32
  mut topics : Array[@model.Topic]
  mut phase : Phase
  mut session : Int32
  mut timer : Int32
  mut retry_ms : Int32
  mut revision : UInt64
  mut sample : @model.Values?
  mut outage : Bool
  mut refreshing : Bool
  mut watching : Bool
  mut watch_id : UInt64
  mut watch_pending : Bool
  mut history_disabled : Bool
}

///|
pub fn Client::new(emit : (Effect) -> Unit) -> Client {
  {
    emit,
    parser: @sse.Parser::new(),
    batch_end: false,
    buffered: 0,
    topics: [],
    phase: Idle,
    session: 0,
    timer: 0,
    retry_ms: 500,
    revision: 0UL,
    sample: None,
    outage: false,
    refreshing: false,
    watching: false,
    watch_id: 0UL,
    watch_pending: false,
    history_disabled: false,
  }
}

///|
/// Recheck on every decoded event. Publishing an earlier event can
/// synchronously replace the subscription during the same chunk.
fn Client::current(self : Client, id : Int32) -> Bool {
  id == self.session && self.phase is Connected
}

///|
fn Client::arm(self : Client, ms : Int32) -> Unit {
  self.timer += 1
  (self.emit)(SetTimer(self.timer, ms))
}

///|
fn Client::connect(self : Client) -> Unit {
  self.session += 1
  self.revision = 0UL
  self.outage = false
  self.arm(5000)
  self.observe()
}

///|
/// Retire the previous generation and revoke its write authority until the
/// replacement selection supplies its own complete snapshot.
fn Client::reselect(self : Client) -> Unit {
  (self.emit)(Close)
  self.sample = None
  (self.emit)(Reselecting)
  self.connect()
}

///|
pub fn Client::subscribe(self : Client, topics : Array[@model.Topic]) -> Unit {
  let previous = self.topics.length()
  for topic in topics {
    if !self.topics.contains(topic) {
      self.topics.push(topic)
    }
  }
  guard self.topics.length() != previous else { return }
  match self.phase {
    Idle => self.connect()
    Connected => self.reselect()
    Retrying => ()
  }
}

///|
pub fn Client::unsubscribe(self : Client, topics : Array[@model.Topic]) -> Unit {
  let remaining = self.topics.filter(t => !topics.contains(t))
  guard remaining.length() != self.topics.length() else { return }
  self.topics = remaining
  self.sample = None
  if self.topics.is_empty() {
    self.phase = Idle
    self.refreshing = false
    self.retry_ms = 500
    self.arm(0)
    (self.emit)(Close)
    if self.watching {
      (self.emit)(History(None))
    }
  } else if self.phase is Connected {
    self.reselect()
  }
}

///|
/// Reopening the view fences replies to earlier history requests.
pub fn Client::watch_history(self : Client, open : Bool) -> Unit {
  guard !self.history_disabled && self.watching != open else { return }
  self.watching = open
  if open {
    self.watch_id += 1UL
  }
  if self.phase is Connected {
    self.reselect()
  }
}

///|
/// Coalesce repeated clicks until the server answers with a snapshot.
pub fn Client::refresh(self : Client) -> Unit {
  guard self.phase is Connected && !self.refreshing else { return }
  self.refreshing = true
  self.reselect()
}

///|
pub fn Client::is_refreshing(self : Client) -> Bool {
  self.refreshing
}

///|
fn Client::unavailable(self : Client) -> Unit {
  self.sample = None
  self.refreshing = false
  (self.emit)(Changed(None))
}

///|
fn Client::disconnected(
  self : Client,
  id : Int32,
  invalid_selection~ : Bool = false,
) -> Unit {
  guard self.current(id) else { return }
  self.phase = Retrying
  (self.emit)(Close)
  self.unavailable()
  if self.watching {
    (self.emit)(History(None))
  }
  // Replaying a rejected watch on every reconnect would also interrupt
  // regular snapshots. Suspend only history until page reload.
  if invalid_selection && self.watch_pending {
    self.history_disabled = true
    self.watching = false
  }
  self.arm(self.retry_ms)
  self.retry_ms = (self.retry_ms * 2).min(4000)
}

///|
pub fn Client::timeout(self : Client, token : Int32) -> Unit {
  guard token == self.timer else { return }
  match self.phase {
    Idle => ()
    Retrying => self.connect()
    Connected => self.disconnected(self.session)
  }
}

///|
fn[T] pick(next : T?, last : T?) -> T? {
  if next is Some(_) {
    next
  } else {
    last
  }
}

///|
fn merge(last : @model.Values, next : @model.Values) -> @model.Values {
  {
    hostname: pick(next.hostname, last.hostname),
    uptime_seconds: pick(next.uptime_seconds, last.uptime_seconds),
    network: pick(next.network, last.network),
    maintenance: pick(next.maintenance, last.maintenance),
    memory: pick(next.memory, last.memory),
  }
}

///|
/// Only a complete snapshot establishes a baseline for deltas. Invalid
/// frames or a gap in the connection's sequence require a new subscription.
fn Client::message(self : Client, id : Int32, text : String) -> Unit {
  guard self.current(id) else { return }
  let frame = @model.decode_frame(text) catch {
    _ => return self.disconnected(id)
  }
  match frame {
    Progress(id, stage) =>
      // Progress never restores the delta baseline or moves the status timeout.
      if self.watching &&
        self.watch_id == id &&
        self.topics.contains(Maintenance) &&
        self.outage {
        self.watch_pending = false
        (self.emit)(Progress(stage))
      }
    History(id, window) =>
      if self.watching && self.watch_id == id {
        self.watch_pending = false
        (self.emit)(History(window))
      }
    Heartbeat =>
      // Liveness is not a reply to an outstanding snapshot request.
      if self.sample is Some(_) && !self.refreshing {
        self.arm(5000)
      }
    Unavailable => {
      self.outage = true
      self.arm(5000)
      self.unavailable()
    }
    Snapshot(revision, values) | Update(revision, values) => {
      guard @service.next_revision(self.revision, revision) else {
        return self.disconnected(id)
      }
      self.revision = revision
      let snapshot = frame is Snapshot(_, _)
      let restored = !snapshot &&
        self.sample is Some(prior) &&
        values.restores_control(prior)
      let plan = @service.reading_plan(
        snapshot~,
        baseline=self.sample is Some(_),
        restored~,
      )
      let sample = match plan {
        Replace => values
        Refresh => {
          self.refresh()
          return
        }
        Merge => {
          guard self.sample is Some(last) else { return self.disconnected(id) }
          merge(last, values)
        }
        Reconnect => return self.disconnected(id)
      }
      guard self.topics.contains(Hostname) == (sample.hostname is Some(_)) &&
        self.topics.contains(Uptime) == (sample.uptime_seconds is Some(_)) &&
        self.topics.contains(Network) == (sample.network is Some(_)) &&
        self.topics.contains(Maintenance) == (sample.maintenance is Some(_)) &&
        self.topics.contains(Memory) == (sample.memory is Some(_)) else {
        return self.disconnected(id)
      }
      if snapshot {
        self.refreshing = false
      }
      if !self.refreshing {
        self.arm(5000)
      }
      self.retry_ms = 500
      self.outage = false
      self.sample = Some(sample)
      (self.emit)(Changed(Some(sample)))
    }
  }
}
