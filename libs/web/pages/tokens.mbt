///|
let tip : @css.Anchor = @css.anchor(name="--tip")

///|
let c_page : @css.ColorVar = @css.color_var(Hex(0xffffff), dark=Hex(0x0b101a))

///|
let c_surface : @css.ColorVar = @css.color_var(
  Hex(0xffffff),
  dark=Hex(0x101925),
)

///|
let c_text : @css.ColorVar = @css.color_var(Hex(0x111b31), dark=Hex(0xedf3ff))

///|
let c_sub : @css.ColorVar = @css.color_var(Hex(0x44536d), dark=Hex(0xb9c7de))

///|
let c_muted : @css.ColorVar = @css.color_var(Hex(0x596980), dark=Hex(0x9cacc4))

///|
let c_border : @css.ColorVar = @css.color_var(Hex(0xdce3ee), dark=Hex(0x29364a))

///|
let c_grid : @css.ColorVar = @css.color_var(Hex(0xdce5f1), dark=Hex(0x2b394f))

///|
let c_soft : @css.ColorVar = @css.color_var(Hex(0xf2f6fb), dark=Hex(0x192638))

///|
let c_accent : @css.ColorVar = @css.color_var(Hex(0x3543e9), dark=Hex(0x95adff))

///|
let c_secondary : @css.ColorVar = @css.color_var(
  Hex(0x007e78),
  dark=Hex(0x47dfc4),
)

///|
let c_positive : @css.ColorVar = @css.color_var(
  Hex(0x007555),
  dark=Hex(0x57e4ae),
)

///|
let c_control : @css.ColorVar = @css.color_var(
  Hex(0x7f90a7),
  dark=Hex(0x657a98),
)

///|
let c_track : @css.ColorVar = @css.color_var(Hex(0xc2cfef), dark=Hex(0x435579))

///|
let c_dots : @css.ColorVar = @css.color_var(Hex(0xacbee4), dark=Hex(0x465f8e))

///|
let c_glow : @css.ColorVar = @css.color_var(Hex(0xe7edff), dark=Hex(0x17284a))

///|
let c_warn : @css.ColorVar = @css.color_var(Hex(0x914206), dark=Hex(0xffc482))

///|
let c_negative : @css.ColorVar = @css.color_var(
  Hex(0xfff4df),
  dark=Hex(0x342617),
)

///|
let colors : Array[(String, @css.ColorVar)] = [
  ("page", c_page),
  ("surface", c_surface),
  ("text", c_text),
  ("sub", c_sub),
  ("muted", c_muted),
  ("border", c_border),
  ("grid", c_grid),
  ("soft", c_soft),
  ("accent", c_accent),
  ("secondary", c_secondary),
  ("positive", c_positive),
  ("control", c_control),
  ("track", c_track),
  ("dots", c_dots),
  ("glow", c_glow),
  ("warn", c_warn),
  ("negative", c_negative),
]

///|
const TOUCH = 44

///|
const GAP = 8

///|
let control_height : @css.Rule = MinHeight(Px(TOUCH))

///|
let field_gap : @css.Rule = Gap([Px(GAP)])

///|
let touch_square : @css.Style = [Width(Px(TOUCH)), Height(Px(TOUCH))]

///|
let centered_row : @css.Style = [Display(Flex), AlignItems(Center)]

///|
let icon_control : @css.Style = [..touch_square, Color(Var(c_sub))]

///|
let scope_hint : @css.Style = [
  Gap([Px(6)]),
  FontSize(Px(13)),
  Color(Var(c_sub)),
]

///|
let separator : @css.Style = [
  Height(Px(18)),
  Width(Px(1)),
  Background([Var(c_border)]),
  Margin([Px(0), Px(GAP), Px(0), Px(2 * GAP)]),
]

///|
let control_radius : @css.Rule = BorderRadius([Px(6)])

///|
let subtle_border : @css.Rule = Border([Px(1), Solid, Var(c_border)])

///|
let caption : @css.Rule = FontSize(Px(13))
