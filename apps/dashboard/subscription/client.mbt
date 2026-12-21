///|
/// The host carries out these effects. Pass connection and timer IDs back
/// unchanged so callbacks left over from older sessions are harmless.
pub(all) enum Effect {
  Open(Int32)
  Observe(Int32, String)
  NextBatch(Int32)
  Send(String)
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
  Connecting
  Connected
  Retrying
}

///|
/// One subscription set and one connection, independent of the DOM.
struct Client {
  emit : (Effect) -> Unit
  events : Bool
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
  mut switching : Bool
  mut watching : Bool
  mut watch_id : UInt64
  mut watch_pending : Bool
  mut history_disabled : Bool
}

///|
pub fn Client::new(emit : (Effect) -> Unit, events~ : Bool = false) -> Client {
  {
    emit,
    events,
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
    switching: false,
    watching: false,
    watch_id: 0UL,
    watch_pending: false,
    history_disabled: false,
  }
}

///|
fn Client::arm(self : Client, ms : Int32) -> Unit {
  self.timer += 1
  (self.emit)(SetTimer(self.timer, ms))
}

///|
fn Client::connect(self : Client) -> Unit {
  self.session += 1
  self.phase = Connecting
  self.revision = 0UL
  self.outage = false
  self.switching = false
  self.watch_pending = false
  self.arm(5000)
  if self.events {
    self.observe()
  } else {
    (self.emit)(Open(self.session))
  }
}

///|
fn Client::send(self : Client, cmd : @model.Command) -> Unit {
  if self.events {
    if !self.topics.is_empty() {
      (self.emit)(Close)
      self.sample = None
      (self.emit)(Reselecting)
      self.connect()
    }
    return
  }
  if cmd is WatchHistory(_) {
    self.watch_pending = true
  }
  (self.emit)(Send(cmd.encode()))
}

///|
/// A changed selection may cross an old delta or snapshot already on the wire.
/// Wait for the new selection's snapshot under a fixed deadline.
fn Client::change(self : Client, cmd : @model.Command) -> Unit {
  if !self.topics.is_empty() {
    self.switching = true
    self.sample = None
    self.arm(5000)
  }
  self.send(cmd)
}

///|
pub fn Client::subscribe(self : Client, topics : Array[@model.Topic]) -> Unit {
  let added = []
  for topic in topics {
    if !self.topics.contains(topic) {
      self.topics.push(topic)
      added.push(topic)
    }
  }
  guard !added.is_empty() else { return }
  match self.phase {
    Idle => self.connect()
    Connected => self.change(Subscribe(added))
    Connecting | Retrying => ()
  }
}

///|
pub fn Client::unsubscribe(self : Client, topics : Array[@model.Topic]) -> Unit {
  let removed = self.topics.filter(t => topics.contains(t))
  guard !removed.is_empty() else { return }
  self.topics = self.topics.filter(t => !topics.contains(t))
  self.sample = None
  if self.phase is Connected {
    self.change(Unsubscribe(removed))
  }
  if self.topics.is_empty() {
    self.phase = Idle
    self.refreshing = false
    self.retry_ms = 500
    self.arm(0)
    (self.emit)(Close)
    if self.watching {
      (self.emit)(History(None))
    }
  }
}

///|
/// Follow the page's existing connection. Reopening the view fences any
/// reply to an earlier watch still in transit on that same connection.
pub fn Client::watch_history(self : Client, open : Bool) -> Unit {
  guard !self.history_disabled && self.watching != open else { return }
  self.watching = open
  if open {
    self.watch_id += 1UL
  }
  if self.phase is Connected {
    self.send(if open { WatchHistory(self.watch_id) } else { UnwatchHistory })
  }
}

///|
/// Coalesce repeated clicks until the server answers with a snapshot.
pub fn Client::refresh(self : Client) -> Unit {
  guard self.phase is Connected && !self.refreshing else { return }
  self.refreshing = true
  self.arm(5000)
  self.send(Refresh)
}

///|
pub fn Client::is_refreshing(self : Client) -> Bool {
  self.refreshing
}

///|
pub fn Client::opened(self : Client, id : Int32) -> Unit {
  guard id == self.session && self.phase is Connecting else { return }
  self.phase = Connected
  self.arm(5000)
  self.send(Subscribe(self.topics))
  if self.watching {
    self.send(WatchHistory(self.watch_id))
  }
}

///|
fn Client::unavailable(self : Client) -> Unit {
  self.sample = None
  self.switching = false
  self.refreshing = false
  (self.emit)(Changed(None))
}

///|
pub fn Client::disconnected(
  self : Client,
  id : Int32,
  invalid_command~ : Bool = false,
) -> Unit {
  guard id == self.session &&
    (self.phase is Connecting || self.phase is Connected) else {
    return
  }
  self.phase = Retrying
  (self.emit)(Close)
  self.unavailable()
  if self.watching {
    (self.emit)(History(None))
  }
  // Replaying a rejected watch on every reconnect would also interrupt
  // regular snapshots. Suspend only history until page reload.
  if invalid_command && self.watch_pending {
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
    Connecting | Connected => self.disconnected(self.session)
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
pub fn Client::message(self : Client, id : Int32, text : String) -> Unit {
  guard id == self.session && self.phase is Connected else { return }
  let frame = @model.decode_frame(text) catch {
    _ => return self.disconnected(id)
  }
  match frame {
    Progress(id, stage) =>
      // Topic changes clear the delta baseline without ending an outage.
      // Progress never restores that baseline or moves the status timeout.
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
      guard revision > self.revision && revision - self.revision == 1UL else {
        return self.disconnected(id)
      }
      self.revision = revision
      let sample = if frame is Snapshot(_, _) {
        values
      } else {
        if self.switching && revision > 1UL {
          return
        }
        guard self.sample is Some(last) else { return self.disconnected(id) }
        if values.restores_control(last) {
          self.refresh()
          return
        }
        merge(last, values)
      }
      guard self.topics.contains(Hostname) == (sample.hostname is Some(_)) &&
        self.topics.contains(Uptime) == (sample.uptime_seconds is Some(_)) &&
        self.topics.contains(Network) == (sample.network is Some(_)) &&
        self.topics.contains(Maintenance) == (sample.maintenance is Some(_)) &&
        self.topics.contains(Memory) == (sample.memory is Some(_)) else {
        if self.switching {
          return
        }
        return self.disconnected(id)
      }
      if frame is Snapshot(_, _) {
        self.switching = false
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
