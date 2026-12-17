///|
/// Business components. Instances are identified by their purpose and
/// target. Per-device data, browser state, labels and styling stay outside.
#derive(Eq, Debug)
pub(all) enum Card {
  Throughput
  Interface(Port)
  Diagnostics
  Dns
  Clients
  Radio
  Settings(Editor)
  Device
  Memory
  Trend
}

///|
/// The same library is used for page composition and independent mounting.
/// A page can use either port, either network editor or the trend on its own.
pub fn card_library() -> Array[Card] {
  [
    Throughput,
    Interface(Wan),
    Interface(Lan),
    Diagnostics,
    Dns,
    Clients,
    Radio,
    Settings(Wireless),
    Settings(Wired),
    Settings(System),
    Device,
    Memory,
    Trend,
  ]
}

///|
/// Use a required, typed element in the card as its mount point.
pub fn Card::anchor(self : Card) -> Element {
  match self {
    Throughput => TrafficPlot
    Interface(port) => Link(port)
    Diagnostics => Diagnostics
    Dns => Dns
    Clients => Leases
    Radio => WifiState
    Settings(editor) => Panel(editor)
    Device => Hostname
    Memory => Bar
    Trend => Plot
  }
}

///|
/// Each component declares the inputs it reads. The trend uses identity and
/// uptime to separate samples from different machines and restarts.
pub fn Card::topics(self : Card) -> Array[@model.Topic] {
  match self {
    Throughput | Interface(Lan) => [Network]
    Interface(Wan) | Diagnostics | Dns | Clients | Radio => [Network, Uptime]
    Settings(_) => [Network, Uptime, Maintenance]
    Device => [Hostname, Uptime]
    Memory => [Memory]
    Trend => [Hostname, Uptime, Memory]
  }
}

///|
pub fn page_topics(cards : Array[Card]) -> Array[@model.Topic] {
  let topics : Array[@model.Topic] = []
  for card in cards {
    for topic in card.topics() {
      if !topics.contains(topic) {
        topics.push(topic)
      }
    }
  }
  if topics.is_empty() {
    // A page with only its status header still tracks the device clock.
    topics.push(Uptime)
  }
  topics
}
