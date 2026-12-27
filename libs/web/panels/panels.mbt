///|
using @components {card, field, reading, readings, split_row}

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
  let status = selector(DhcpStatus)
  let reservations = selector(Reservations)
  [
    Group([status, reservations], [..@design.stack(5), OverflowWrap(Anywhere)]),
    Group([status, reservations.child(@css.tag(Span))], @design.muted_caption),
    Group(
      [
        status.attr_eq("data-state", "absent"),
        status.descendant(@css.tag(Span).empty()),
        reservations.attr_eq("data-state", "absent"),
      ],
      [Display(None)],
    ),
    ..dhcp_rules(),
    ..reservation_rules(),
  ]
}
