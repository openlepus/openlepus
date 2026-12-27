///|
pub const SPACE_1 = 4

///|
pub const SPACE_2 = 8

///|
pub const SPACE_3 = 12

///|
pub const SPACE_4 = 16

///|
pub const SPACE_5 = 24

///|
pub const SPACE_6 = 32

///|
pub const ICON_GAP : Int32 = SPACE_1

///|
pub const CONTROL_GAP : Int32 = SPACE_2

///|
pub const FIELD_GAP : Int32 = SPACE_3

///|
pub const PANEL_INSET : Int32 = SPACE_4

///|
pub const SECTION_GAP : Int32 = SPACE_5

///|
pub const TOUCH = 44

///|
pub const CONTROL_RADIUS = 8

///|
pub const PANEL_RADIUS = 12

///|
pub const BODY = 14

///|
pub const LABEL = 13

///|
pub const TITLE = 18

///|
pub const METRIC = 28

///|
fn pair(day : Int32, night : Int32) -> @spiro.ColorValue {
  Var(@spiro.color_var(Hex(day), dark=Hex(night)))
}

///|
pub let page : @spiro.ColorValue = pair(0xffffff, 0x0b101a)

///|
pub let surface : @spiro.ColorValue = pair(0xf5f7fb, 0x101925)

///|
pub let text : @spiro.ColorValue = pair(0x111b31, 0xedf3ff)

///|
pub let secondary : @spiro.ColorValue = pair(0x53627a, 0xb9c7de)

///|
pub let border : @spiro.ColorValue = pair(0xdce3ee, 0x29364a)

///|
pub let accent : @spiro.ColorValue = pair(0x3543e9, 0x95adff)

///|
pub let selected : @spiro.ColorValue = pair(0xedefff, 0x21294f)

///|
pub let upload : @spiro.ColorValue = pair(0x007e78, 0x47dfc4)

///|
pub let positive : @spiro.ColorValue = pair(0x007555, 0x57e4ae)

///|
pub let warning : @spiro.ColorValue = pair(0xa05000, 0xffc477)

///|
pub let danger : @spiro.ColorValue = pair(0xc5334b, 0xff92a3)
