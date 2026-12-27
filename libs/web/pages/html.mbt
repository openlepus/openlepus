///|
using @view {
  action_grid,
  actions,
  button,
  checkbox,
  confirmation,
  data_table,
  disclosure,
  editor_panel,
  feedback,
  file_picker,
  form_grid,
  group,
  heading,
  hint,
  icon_button,
  inline_text,
  operation_status,
  pagination,
  progress,
  reading,
  settings_panel,
  split_row,
  text_input,
}

///|
type Attribute = @html.Attribute[@ui.Element]

///|
type Tag = @html.Tag

///|
type StyleRegistry = @html.StyleRegistry

///|
fn el(
  tag : Tag,
  attrs~ : Array[Attribute] = [],
  children : Array[View],
) -> View {
  Element(tag, attrs, children)
}

///|
fn div(class_name : String, children : Array[View]) -> View {
  el(Div, attrs=[Class(class_name)], children)
}

///|
type View = @view.View[@ui.Element]
