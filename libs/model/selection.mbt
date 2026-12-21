///|
/// A request replaces the whole read-only selection. Omit watch when the
/// history view is closed. Reopening it uses a new positive identifier.
pub const EVENTS_PATH = "/api/v1/events"

///|
#derive(Eq, Debug)
pub(all) struct Selection {
  topics : Array[Topic]
  watch : UInt64?
}

///|
pub fn Selection::encode(self : Selection) -> String {
  let fields : Map[String, Json] = {
    "topics": Json::array(self.topics.map(t => Json::string(t.wire_name()))),
  }
  if self.watch is Some(id) {
    fields["watch"] = Json::string(id.to_string())
  }
  Json::object(fields).stringify()
}

///|
pub fn Selection::decode(text : String) -> Selection raise StatusError {
  let fields = message(text)
  guard fields.get("topics") is Some(Array(items)) && !items.is_empty() else {
    raise InvalidResponse
  }
  let topics = []
  for item in items {
    guard item is String(name) else { raise InvalidResponse }
    let value = topic(name)
    guard !topics.contains(value) else { raise InvalidResponse }
    topics.push(value)
  }
  let watch = match fields.get("watch") {
    Some(String(id)) if fields.length() == 2 => Some(watch_id(id))
    None if fields.length() == 1 => None
    _ => raise InvalidResponse
  }
  { topics, watch, }
}
