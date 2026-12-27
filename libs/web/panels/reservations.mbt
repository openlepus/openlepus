///|
pub let reservation_section : @components.EditorProps[@ui.Element, @ui.Message] = {
  id: Reservations,
  title: Reservations,
  hint: (ReservationHint, ReservationHelp),
}

///|
pub let mac_input : (Int32) -> @ui.Element = i => ReservationMac(i)

///|
pub let ip_input : (Int32) -> @ui.Element = i => ReservationIp(i)

///|
pub let editor : @components.Editor[@ui.Element, @ui.Message] = @components.editor(
  ReservationList,
  ReservationRow,
  [(ReservationMac, mac_input), (ReservationIp, ip_input)],
  remove=(RemoveReservation, i => RemoveReservation(i)),
  add=AddReservation,
)

///|
pub fn reservations(lang : @ui.Locale) -> View {
  editor.section(
    key => lang.text(key),
    reservation_section,
    state="absent",
    ltr=true,
  )
}

///|
fn reservation_rules() -> @css.Stylesheet {
  let list = selector(editor.list)
  let add = selector(reservation_section.id).child(@css.tag(Button))
  [
    Global(selector(reservation_section.id), @design.separated_section),
    ..@design.editable_rows(list, add~),
    Global(
      selector(reservation_section.id)
      .attr_eq("data-state", "saved")
      .child(@css.tag(Button)),
      [Display(None)],
    ),
  ]
}
