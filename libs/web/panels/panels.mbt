///|
using @components {card, field, reading, split_row}

///|
#derive(Eq)
pub(all) enum Reading {
  Address(String)
  Counters(String, String)
  Label(@ui.Message)
  Status(String, @ui.Message)
  Blank
}

///|
type View = @components.View[@ui.Element]

///|
fn selector(id : @ui.Element) -> @css.Selector {
  @css.id(id.id())
}

///|
pub fn wired_rules() -> @css.Stylesheet {
  [
    ..@design.summary_rules(selector(dhcp.id), selector(reservation_section.id)),
    ..dhcp_rules(),
    ..reservation_rules(),
  ]
}
