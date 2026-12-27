///|
type Html = @html.Node[@ui.Element]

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
  children : Array[Html],
) -> Html {
  Element(tag, attrs, children)
}

///|
fn div(class_name : String, children : Array[Html]) -> Html {
  el(Div, attrs=[Class(class_name)], children)
}

///|
type View = @view.View[@ui.Element]

///|
fn actions(children : Array[Html]) -> Html {
  @view.actions(children.map(node => @view.from_node(node))).to_node()
}

///|
fn node(view : View) -> Html {
  view.to_node()
}
