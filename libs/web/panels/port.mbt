///|
pub fn port(
  name : @ui.Port,
) -> Array[@components.Field[@ui.Element, @model.PortStatus, Reading]] {
  [
    field(Ip(name), p => Address(p.address), ltr=true),
    field(Flow(name), p => Counters(p.rx, p.tx)),
  ]
}

///|
let port_style : @css.Style = @design.stack(6)

///|
pub fn port_card(
  lang : @ui.Locale,
  name : @ui.Port,
  heading~ : (String, String) -> View,
  details~ : Array[View],
) -> View {
  let (title, initial, symbol) : (@ui.Message, @ui.Message, String) = match
    name {
    Wan => (Wan, Checking, "globe")
    Lan => (Lan, Local, "ethernet-port")
  }
  Element(
    Div,
    [Class("ui-card ui-port"), Inline(@design.card), Inline(port_style)],
    [
      split_row([
        heading(lang.text(title), symbol),
        reading(Link(name), placeholder=lang.text(initial)),
      ]),
      ..port(name).map(field => {
        let style = if field.id is Ip(_) { Some(@design.metric) } else { None }
        field.view(placeholder="—", style?)
      }),
      ..details,
    ],
  )
}
