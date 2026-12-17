///|
const HOSTNAME_TOPIC = "system.hostname"

///|
const UPTIME_TOPIC = "system.uptime"

///|
const MEMORY_TOPIC = "system.memory"

///|
const NETWORK_TOPIC = "network.status"

///|
const MAINTENANCE_TOPIC = "system.maintenance"

///|
fn Topic::wire_name(self : Topic) -> String {
  match self {
    Hostname => HOSTNAME_TOPIC
    Uptime => UPTIME_TOPIC
    Network => NETWORK_TOPIC
    Maintenance => MAINTENANCE_TOPIC
    Memory => MEMORY_TOPIC
  }
}

///|
fn topic(name : String) -> Topic raise StatusError {
  match name {
    HOSTNAME_TOPIC => Hostname
    UPTIME_TOPIC => Uptime
    NETWORK_TOPIC => Network
    MAINTENANCE_TOPIC => Maintenance
    MEMORY_TOPIC => Memory
    _ => raise InvalidResponse
  }
}

///|
fn message(text : String) -> Map[String, Json] raise StatusError {
  let json = @json.parse(text, reject_duplicate_keys=true) catch {
    _ => raise InvalidResponse
  }
  guard json is Object(fields) else { raise InvalidResponse }
  fields
}

///|
/// Encode a dashboard command. Subscription changes require at least one topic.
///
/// ```mbt check
/// test {
///   let command : @model.Command = Subscribe([Hostname, Uptime])
///   assert_true(@model.decode_command(command.encode()) == command)
/// }
/// ```
pub fn Command::encode(self : Command) -> String {
  let json : Json = match self {
    Refresh => { "type": "refresh" }
    WatchHistory(id) =>
      { "type": "watch-history", "watch": Json::string(id.to_string()) }
    UnwatchHistory => { "type": "unwatch-history" }
    Subscribe(topics) | Unsubscribe(topics) => {
      let name = if self is Subscribe(_) { "subscribe" } else { "unsubscribe" }
      {
        "type": Json::string(name),
        "topics": Json::array(topics.map(t => Json::string(t.wire_name()))),
      }
    }
  }
  json.stringify()
}

///|
fn watch_id(text : String) -> UInt64 raise StatusError {
  let id = counter(text)
  guard id > 0UL else { raise InvalidResponse }
  id
}

///|
/// Reject the entire command if any topic is unknown.
pub fn decode_command(text : String) -> Command raise StatusError {
  let fields = message(text)
  match (fields.length(), fields) {
    (1, { "type": String("refresh"), .. }) => Refresh
    (1, { "type": String("unwatch-history"), .. }) => UnwatchHistory
    (2, { "type": String("watch-history"), "watch": String(id), .. }) =>
      WatchHistory(watch_id(id))
    (
      2,
      {
        "type": String("subscribe" | "unsubscribe" as name),
        "topics": Array(items),
        ..
      },
    ) => {
      guard !items.is_empty() else { raise InvalidResponse }
      let topics = items.map(item => {
        guard item is String(key) else { raise InvalidResponse }
        topic(key)
      })
      if name == "subscribe" {
        Subscribe(topics)
      } else {
        Unsubscribe(topics)
      }
    }
    _ => raise InvalidResponse
  }
}

///|
fn Values::data(self : Values) -> Json {
  let fields : Map[String, Json] = Map([])
  if self.hostname is Some(name) {
    fields[Topic::Hostname.wire_name()] = Json::string(name)
  }
  if self.uptime_seconds is Some(seconds) {
    fields[Topic::Uptime.wire_name()] = Json::string(seconds.to_string())
  }
  if self.memory is Some(memory) {
    fields[Topic::Memory.wire_name()] = {
      "total_bytes": Json::string(memory.total_bytes.to_string()),
      "available_bytes": Json::string(memory.available_bytes.to_string()),
    }
  }
  if self.network is Some(n) {
    fields[Topic::Network.wire_name()] = @json.ToJson::to_json(n)
  }
  if self.maintenance is Some(stage) {
    fields[Topic::Maintenance.wire_name()] = @json.ToJson::to_json(stage)
  }
  Json::object(fields)
}

///|
/// Encode a validated sample or a control frame.
///
/// ```mbt check
/// test {
///   let frame : @model.Frame = Heartbeat
///   assert_true(@model.decode_frame(frame.encode()) == frame)
/// }
/// ```
pub fn Frame::encode(self : Frame) -> String {
  let json : Json = match self {
    Unavailable => { "type": "unavailable" }
    Heartbeat => { "type": "heartbeat" }
    Progress(id, stage) =>
      {
        "type": "progress",
        "watch": Json::string(id.to_string()),
        "stage": @json.to_json(stage),
      }
    History(id, journal) =>
      {
        "type": "history",
        "watch": Json::string(id.to_string()),
        "data": match journal {
          Some(window) => @json.ToJson::to_json(window)
          None => Json::null()
        },
      }
    Snapshot(revision, values) | Update(revision, values) => {
      let name = if self is Snapshot(_, _) { "snapshot" } else { "update" }
      {
        "type": Json::string(name),
        "revision": Json::string(revision.to_string()),
        "data": values.data(),
      }
    }
  }
  json.stringify()
}

///|
fn decode_stage(data : Json) -> Maintenance raise StatusError {
  let stage : Maintenance = @json.from_json(data) catch {
    _ => raise InvalidResponse
  }
  if stage is Writing(percent~) && (percent < 0 || percent > 100) {
    raise InvalidResponse
  }
  stage
}

///|
fn decode_values(fields : Map[String, Json]) -> Values raise StatusError {
  guard !fields.is_empty() else { raise InvalidResponse }
  let mut hostname = None
  let mut uptime_seconds = None
  let mut memory = None
  let mut network = None
  let mut maintenance = None
  for key, value in fields {
    match (topic(key), value) {
      (Hostname, String(name)) => {
        guard !name.trim().is_empty() else { raise EmptyHostname }
        hostname = Some(name)
      }
      (Uptime, String(seconds)) => uptime_seconds = Some(counter(seconds))
      (Maintenance, data) => maintenance = Some(decode_stage(data))
      (Network, data) => {
        let status : NetworkSample = @json.from_json(data) catch {
          _ => raise InvalidResponse
        }
        if status.evidence is Some(evidence) && !evidence.valid() {
          raise InvalidResponse
        }
        if status.traffic is Some(rate) &&
          (
            rate.interval_ms == 0UL ||
            rate.at_ms < rate.interval_ms ||
            rate.download_bps < 0.0 ||
            rate.upload_bps < 0.0 ||
            !rate.download_bps.is_finite() ||
            !rate.upload_bps.is_finite()
          ) {
          raise InvalidResponse
        }
        network = Some(status)
      }
      (Memory, Object(pair)) => {
        guard pair.length() == 2 &&
          pair
          is {
            "total_bytes": String(total),
            "available_bytes": String(available),
            ..
          } else {
          raise InvalidResponse
        }
        let total_bytes = counter(total)
        let available_bytes = counter(available)
        guard available_bytes <= total_bytes else { raise InconsistentMemory }
        memory = Some({ total_bytes, available_bytes, })
      }
      _ => raise InvalidResponse
    }
  }
  { hostname, uptime_seconds, memory, network, maintenance, }
}

///|
/// A null window reports unavailability, distinct from a valid empty log.
/// Reject extra fields even if the derived decoder could ignore them.
fn decode_history(data : Json) -> Journal? raise StatusError {
  if data is Null {
    return None
  }
  let journal : Journal = @json.from_json(data) catch {
    _ => raise InvalidResponse
  }
  if (journal.network is None && journal.manager is None) ||
    (journal.network is Some(window) && !window.valid(Network)) ||
    (journal.manager is Some(window) && !window.valid(Manager)) ||
    (
      journal.network is Some(a) &&
      journal.manager is Some(b) &&
      a.boot != b.boot
    ) ||
    @json.ToJson::to_json(journal) != data {
    raise InvalidResponse
  }
  Some(journal)
}

///|
/// Decode a whole message before applying any of its readings.
pub fn decode_frame(text : String) -> Frame raise StatusError {
  let fields = message(text)
  match (fields.length(), fields) {
    (1, { "type": String("unavailable"), .. }) => Unavailable
    (1, { "type": String("heartbeat"), .. }) => Heartbeat
    (3, { "type": String("progress"), "watch": String(id), "stage": stage, .. }) =>
      Progress(watch_id(id), decode_stage(stage))
    (3, { "type": String("history"), "watch": String(id), "data": data, .. }) =>
      History(watch_id(id), decode_history(data))
    (
      3,
      {
        "type": String("snapshot" | "update" as name),
        "revision": String(revision),
        "data": Object(data),
        ..
      },
    ) => {
      let rev = counter(revision)
      let values = decode_values(data)
      if name == "snapshot" {
        Snapshot(rev, values)
      } else {
        Update(rev, values)
      }
    }
    _ => raise InvalidResponse
  }
}
