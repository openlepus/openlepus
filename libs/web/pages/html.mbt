///|
type Html = @html.Node[@ui.Element]

///|
type Attr = @html.Attr[@ui.Element]

///|
type Tag = @html.Tag

///|
type Styles = @html.Styles

///|
fn el(tag : Tag, attrs~ : Array[Attr] = [], children : Array[Html]) -> Html {
  Element(tag, attrs, children)
}

///|
fn div(class_name : String, children : Array[Html]) -> Html {
  el(Div, attrs=[Class(class_name)], children)
}

///|
let action_style : @css.Style = [..@design.centered_row]

///|
fn actions(children : Array[Html]) -> Html {
  el(Div, attrs=[Inline(action_style)], children)
}
