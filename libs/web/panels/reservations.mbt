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
let group_class = "fields"

///|
pub fn reservations(lang : @ui.Locale) -> Html {
  Element(
    Div,
    [Id(Reservations), DataState("absent")],
    [
      Element(Strong, [], [Text(lang.text(Reservations))]),
      Element(Span, [Id(ReservationHint)], [Text(lang.text(ReservationHelp))]),
      ..editor.nodes(key => lang.text(key), group=[Class(group_class)], input=[
        Dir("ltr"),
      ]),
    ],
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
    Global(list, [ListStyle(None), Padding([Px(0)])]),
    Global(list.empty(), [Display(None)]),
    Global(
      selector(Reservations).attr_eq("data-state", "saved").descendant(add),
      [Display(None)],
    ),
    Global(list.descendant(@css.tag(Li)), [
      Padding([Px(6), Px(0)]),
      BorderBottom([Px(1), Solid, Var(@design.c_border)]),
    ]),
    Global(list.descendant(@css.class_name(group_class)), [@design.columns(180)]),
    Global(list.descendant(@css.tag(Button).enabled()), [
      Color(Var(@design.c_warn)),
      Background([Var(@design.c_page)]),
    ]),
    Global(add.enabled(), [
      Color(Var(@design.c_accent)),
      Background([Var(@design.c_soft)]),
    ]),
  ]
}
