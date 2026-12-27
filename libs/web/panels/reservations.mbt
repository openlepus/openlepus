///|
pub let editor : @components.Editor[@ui.Element, @ui.Message] = @components.editor(
  ReservationList,
  ReservationRow,
  [
    (ReservationMac, i => ReservationMac(i)),
    (ReservationIp, i => ReservationIp(i)),
  ],
  remove=(RemoveReservation, i => RemoveReservation(i)),
  add=(AddReservation, AddReservation),
)

///|
pub fn reservations(lang : @ui.Locale) -> View {
  editor.section(
    key => lang.text(key),
    {
      id: Reservations,
      title: Reservations,
      hint: (ReservationHint, ReservationHelp),
    },
    state="absent",
    ltr=true,
  )
}

///|
fn reservation_rules() -> @css.Stylesheet {
  let list = selector(editor.list)
  let add = selector(editor.add.1)
  [
    Global(selector(Reservations), [
      BorderTop([Px(1), Solid, Var(@design.c_border)]),
      PaddingTop(Px(12)),
      @design.field_gap,
    ]),
    ..@design.editable_rows(list, add~),
    Global(
      selector(Reservations).attr_eq("data-state", "saved").descendant(add),
      [Display(None)],
    ),
  ]
}
