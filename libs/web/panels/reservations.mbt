///|
pub let reservation_section : @components.EditorProps[@ui.Element, @ui.Message] = {
  id: Reservations,
  title: Reservations,
  hint: (ReservationHint, ReservationHelp),
}

///|
pub let editor : @components.Editor[@ui.Element, @ui.Message] = @components.editor(
  ReservationList,
  [ReservationMac, ReservationIp],
  remove=RemoveReservation,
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
