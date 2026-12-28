///|
using @components {field, reading, split_row}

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
