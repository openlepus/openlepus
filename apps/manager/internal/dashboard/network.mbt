///|
async fn counters(dev : String, address : String) -> @model.PortStatus {
  let root = "/sys/class/net/" + dev + "/statistics/"
  {
    address,
    rx: @fs.read_text(root + "rx_bytes").trim().to_owned(),
    tx: @fs.read_text(root + "tx_bytes").trim().to_owned(),
  }
}

///|
async fn network_status() -> @model.NetworkSample? {
  guard @env.get_env_var("OPENLEPUS_ROLE") == Some("router") else {
    return None
  }
  guard @fs.read_text("/run/ports").split(" ").to_array()
    is [wan, ip, lan, gateway] else {
    return None
  }
  let (deadline, settings) = active_settings()
  let leases : Array[@model.Lease] = []
  for line in @fs.read_lines("/run/leases") {
    if line.split(" ").to_array() is [expires, mac, address, name, ..] {
      leases.push({
        expires: expires.to_owned(),
        mac: mac.to_owned(),
        address: address.to_owned(),
        name: if name == "*" {
          ""
        } else {
          name.to_owned()
        },
      })
    }
  }
  let wireless = Some(
    @model.WirelessStatus::decode(@fs.read_text("/run/wifi/status")),
  ) catch {
    _ => None
  }
  Some({
    wireless,
    release: if slot() is Some(_) {
      Some(@fs.read_text("/etc/release").trim().to_owned())
    } else {
      None
    },
    slot: slot(),
    trial: trial_boot(),
    wan: counters(wan.to_owned(), ip.to_owned()),
    lan: counters(lan.to_owned(), gateway.to_owned()),
    online: @fs.read_text("/run/link") == "up",
    leases,
    settings,
    deadline,
  })
}

///|
fn network_cards(lang : @model.Locale) -> Array[Html] {
  guard @env.get_env_var("OPENLEPUS_ROLE") == Some("router") else { return [] }
  let cards : Array[Html] = []
  for (id, title) in [("wan", lang.text("wan")), ("lan", lang.text("lan"))] {
    cards.push(
      div("card ports interface", [
        div("row", [
          el(H2, [Text(title)]),
          el(Span, attrs=[Id(id + "-link")], [
            Text(
              if id == "wan" {
                lang.text("checking")
              } else {
                lang.text("local")
              },
            ),
          ]),
        ]),
        el(Strong, attrs=[Id(id + "-ip")], [Text("—")]),
        el(Span, attrs=[Id(id + "-flow")], [Text("—")]),
      ]),
    )
  }
  cards.push(
    div("card ports leases", [
      network_heading(lang.text("leases"), "M4 4h16v12H4z M12 16v4 M8 20h8"),
      el(Span, attrs=[Id("leases")], [Text(lang.text("reading"))]),
    ]),
  )
  cards.push(wireless_card(lang))
  cards.push(settings_card(lang))
  if slot() is Some(_) {
    cards.push(update_card(lang))
  }
  cards
}

///|
fn editor_toggle(lang : @model.Locale, name : String, label : String) -> Html {
  el(
    Button,
    attrs=[
      Type("button"),
      Class("editor-toggle"),
      Id(name + "-toggle"),
      AriaLabel(label),
      AriaExpanded(false),
      AriaControls(name + "-editor"),
    ],
    [Text(lang.text("settings"))],
  )
}

///|
fn network_heading(title : String, path : String) -> Html {
  el(H2, [
    el(Svg, attrs=[Class("icon"), AriaHidden(true), ViewBox("0 0 24 24")], [
      el(Path, attrs=[PathData(path)], []),
    ]),
    Text(title),
  ])
}
