///|
using @spiro {type Style, type Rule}

///|
pub let row : Style = [Display(Flex), AlignItems(Center)]

///|
pub let between : Rule = JustifyContent(SpaceBetween)

///|
pub let tight : Rule = Gap([Px(@tokens.ICON_GAP)])

///|
pub let regular : Rule = Gap([Px(@tokens.CONTROL_GAP)])

///|
pub let stack : Style = [
  Display(Grid),
  MinWidth(Zero),
  Gap([Px(@tokens.FIELD_GAP)]),
]

///|
pub let caption : Style = [
  Color(@tokens.secondary),
  FontSize(Px(@tokens.LABEL)),
]

///|
pub let body : Style = [Color(@tokens.text), FontSize(Px(@tokens.BODY))]

///|
pub let title : Style = [FontSize(Px(@tokens.TITLE)), FontWeight(650)]

///|
pub let metric : Style = [
  FontSize(Px(@tokens.METRIC)),
  FontWeight(650),
  FontVariantNumeric(TabularNums),
  LetterSpacing(Em(-0.035)),
]

///|
pub let divider : Rule = BorderBottom([Px(1), Solid, Paint(@tokens.border)])

///|
pub let panel : Style = [
  Border([Px(1), Solid, Paint(@tokens.border)]),
  BorderRadius([Px(@tokens.PANEL_RADIUS)]),
  Padding([Px(@tokens.PANEL_INSET)]),
]

///|
pub let surface : Rule = Background([Paint(@tokens.surface)])

///|
pub let focus : Rule = Focus([
  Outline([Px(2), Solid, Paint(@tokens.accent)]),
  OutlineOffset(Px(2)),
])

///|
pub let control : Style = [
  ..row,
  regular,
  MinHeight(Px(@tokens.TOUCH)),
  BorderRadius([Px(@tokens.CONTROL_RADIUS)]),
  Padding([Zero, Px(@tokens.SPACE_3)]),
  focus,
  Hover([surface]),
]

///|
pub let selected : Style = [
  Color(@tokens.accent),
  Background([Paint(@tokens.selected)]),
]

///|
pub let success : Rule = Color(@tokens.positive)

///|
pub let warning : Rule = Color(@tokens.warning)

///|
pub let danger : Rule = Color(@tokens.danger)
