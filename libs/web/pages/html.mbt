///|
/// Element and attribute names form a closed vocabulary. Only Text and
/// attribute values carry data. There is no unescaped markup constructor.
priv enum Html {
  Text(String)
  Sheet(@css.Stylesheet)
  Element(Tag, Array[Attr], Array[Html])
  Void(VoidTag, Array[Attr])
}

///|
priv enum Tag {
  Html
  Head
  Title
  Progress
  Script
  Template
  Table
  Thead
  Tbody
  Tr
  Th
  Td
  Details
  Summary
  Ul
  Li
  Form
  Select
  Option
  A
  Body
  Header
  Main
  Div
  Span
  Label
  Button
  H1
  H2
  H3
  P
  Pre
  Section
  Strong
  Dl
  Dt
  Dd
  I
  Dialog
  Svg
  Use
  Defs
  LinearGradient
  Stop
  Path
  Circle
}

///|
fn Tag::name(self : Tag) -> String {
  match self {
    Html => "html"
    Head => "head"
    Title => "title"
    Form => "form"
    Select => "select"
    Option => "option"
    Progress => "progress"
    Script => "script"
    Template => "template"
    Table => "table"
    Thead => "thead"
    Tbody => "tbody"
    Tr => "tr"
    Th => "th"
    Td => "td"
    Details => "details"
    Summary => "summary"
    Ul => "ul"
    Li => "li"
    A => "a"
    Body => "body"
    Header => "header"
    Main => "main"
    Div => "div"
    Span => "span"
    Label => "label"
    Button => "button"
    H1 => "h1"
    H2 => "h2"
    H3 => "h3"
    P => "p"
    Pre => "pre"
    Section => "section"
    Strong => "strong"
    Dl => "dl"
    Dt => "dt"
    Dd => "dd"
    I => "i"
    Dialog => "dialog"
    Svg => "svg"
    Use => "use"
    Defs => "defs"
    LinearGradient => "linearGradient"
    Stop => "stop"
    Path => "path"
    Circle => "circle"
  }
}

///|
priv enum VoidTag {
  Input
  Meta
  Link
  Img
}

///|
fn VoidTag::name(self : VoidTag) -> String {
  match self {
    Input => "input"
    Meta => "meta"
    Link => "link"
    Img => "img"
  }
}

///|
priv enum Attr {
  Id(@ui.Element)
  Class(String)
  Inline(@css.Style)
  Lang(String)
  Dir(String)
  Charset(String)
  Name(String)
  Value(String)
  Content(String)
  Rel(String)
  Method(String)
  Action(String)
  Href(String)
  Type(String)
  Src(String)
  Alt(String)
  Width(String)
  Height(String)
  Title(String)
  Role(String)
  AriaLive(String)
  AriaLabel(String)
  AriaLabelledby(Array[@ui.Element])
  AriaValuetext(String)
  Commandfor(@ui.Element)
  Command(String)
  Popovertarget(@ui.Element)
  ViewBox(String)
  PreserveAspectRatio(String)
  Fill(String)
  Stroke(String)
  StrokeWidth(String)
  StrokeDasharray(String)
  StrokeLinejoin(String)
  StrokeLinecap(String)
  VectorEffect(String)
  Offset(String)
  StopColor(String)
  StopOpacity(String)
  DataState(String)
  DataRange(Int32)
  DataPoints(Int32)
  AriaValuemin(Int32)
  AriaValuemax(Int32)
  AriaValuenow(Int32)
  Tabindex(Int32)
  Cx(Int32)
  Cy(Int32)
  R(Int32)
  PathLength(Int32)
  X1(Int32)
  Y1(Int32)
  X2(Int32)
  Y2(Int32)
  AriaHidden(Bool)
  AriaControls(@ui.Element)
  AriaExpanded(Bool)
  AriaPressed(Bool)
  Required
  Hidden
  Disabled
  Popover
}

///|
fn escape_html(out : StringBuilder, value : String) -> Unit {
  out.write_string(@html.escape(value).replace_all(old="'", new="&#39;"))
}

///|
fn Attr::write(self : Attr, out : StringBuilder) -> Unit {
  let (name, value) = match self {
    Id(v) => ("id", v.id())
    Class(v) => ("class", v)
    Inline(_) => abort("unresolved inline style")
    Lang(v) => ("lang", v)
    Dir(v) => ("dir", v)
    Charset(v) => ("charset", v)
    Name(v) => ("name", v)
    Value(v) => ("value", v)
    Content(v) => ("content", v)
    Rel(v) => ("rel", v)
    Method(v) => ("method", v)
    Action(v) => ("action", v)
    Href(v) => ("href", v)
    Type(v) => ("type", v)
    Src(v) => ("src", v)
    Alt(v) => ("alt", v)
    Width(v) => ("width", v)
    Height(v) => ("height", v)
    Title(v) => ("title", v)
    Role(v) => ("role", v)
    AriaLive(v) => ("aria-live", v)
    AriaLabel(v) => ("aria-label", v)
    AriaLabelledby(ids) => ("aria-labelledby", ids.map(id => id.id()).join(" "))
    AriaValuetext(v) => ("aria-valuetext", v)
    Commandfor(v) => ("commandfor", v.id())
    Command(v) => ("command", v)
    Popovertarget(v) => ("popovertarget", v.id())
    ViewBox(v) => ("viewBox", v)
    PreserveAspectRatio(v) => ("preserveAspectRatio", v)
    Fill(v) => ("fill", v)
    Stroke(v) => ("stroke", v)
    StrokeWidth(v) => ("stroke-width", v)
    StrokeDasharray(v) => ("stroke-dasharray", v)
    StrokeLinejoin(v) => ("stroke-linejoin", v)
    StrokeLinecap(v) => ("stroke-linecap", v)
    VectorEffect(v) => ("vector-effect", v)
    Offset(v) => ("offset", v)
    StopColor(v) => ("stop-color", v)
    StopOpacity(v) => ("stop-opacity", v)
    DataState(v) => ("data-state", v)
    DataRange(v) => ("data-range", v.to_string())
    DataPoints(v) => ("data-points", v.to_string())
    AriaValuemin(v) => ("aria-valuemin", v.to_string())
    AriaValuemax(v) => ("aria-valuemax", v.to_string())
    AriaValuenow(v) => ("aria-valuenow", v.to_string())
    Tabindex(v) => ("tabindex", v.to_string())
    Cx(v) => ("cx", v.to_string())
    Cy(v) => ("cy", v.to_string())
    R(v) => ("r", v.to_string())
    PathLength(v) => ("pathLength", v.to_string())
    X1(v) => ("x1", v.to_string())
    Y1(v) => ("y1", v.to_string())
    X2(v) => ("x2", v.to_string())
    Y2(v) => ("y2", v.to_string())
    AriaHidden(v) => ("aria-hidden", v.to_string())
    AriaControls(v) => ("aria-controls", v.id())
    AriaExpanded(v) => ("aria-expanded", v.to_string())
    AriaPressed(v) => ("aria-pressed", v.to_string())
    Required => return out.write_string(" required")
    Hidden => return out.write_string(" hidden")
    Disabled => return out.write_string(" disabled")
    Popover => return out.write_string(" popover")
  }
  out.write_char(' ')
  out.write_string(name)
  out.write_string("=\"")
  escape_html(out, value)
  out.write_char('"')
}

///|
// Only presentation attributes can be localized. URLs, input values and
// capability selection are never supplied by a language switch.
fn Attr::localized(self : Attr) -> (String, String)? {
  match self {
    AriaLabel(v) => Some(("aria-label", v))
    AriaValuetext(v) => Some(("aria-valuetext", v))
    Title(v) => Some(("title", v))
    Content(v) => Some(("content", v))
    _ => None
  }
}

///|
fn alternate_text(out : StringBuilder, key : String, value : String) -> Unit {
  out.write_string(" data-l-" + key + "=\"")
  escape_html(out, value)
  out.write_char('"')
}

///|
/// Emit the other locale beside the node that owns it. Firmware pages
/// omit the alternate tree and keep their existing byte budget.
fn Html::write(
  self : Html,
  out : StringBuilder,
  alternate~ : Html? = None,
) -> Unit {
  let (name, attrs) = match self {
    Sheet(sheet) => {
      let css = @css.compile([], sheet~, colors~, optimize=true) catch {
        err => abort(err.to_string())
      }
      out.write_string("<style>")
      out.write_string(css)
      return out.write_string("</style>")
    }
    Text(s) => return escape_html(out, s)
    Element(tag, attrs, _) => (tag.name(), attrs)
    Void(tag, attrs) => (tag.name(), attrs)
  }
  out.write_char('<')
  out.write_string(name)
  // A layout mismatch is a page generation error. Never bind a
  // translation to an unrelated node by position.
  match (self, alternate) {
    (_, None) => ()
    (Element(a, x, children), Some(Element(b, y, siblings))) if a.name() ==
      b.name() &&
      x.length() == y.length() &&
      children.length() == siblings.length() => ()
    (Void(a, x), Some(Void(b, y))) if a.name() == b.name() &&
      x.length() == y.length() => ()
    _ => abort("dashboard locales have different layouts")
  }
  let other_children = match alternate {
    Some(Element(_, other, _)) | Some(Void(_, other)) => {
      for i, attr in attrs {
        if attr.localized() is Some((key, value)) &&
          other[i].localized() is Some((name, translation)) &&
          key == name &&
          translation != value {
          alternate_text(out, key, translation)
        }
      }
      match alternate {
        Some(Element(_, _, items)) => items
        _ => []
      }
    }
    _ => []
  }
  if self is Element(_, _, children) && alternate is Some(_) {
    for i, child in children {
      if (child is Text(_)) != (other_children[i] is Text(_)) {
        abort("dashboard locales have different text nodes")
      }
      if child is Text(value) &&
        other_children[i] is Text(translation) &&
        value != translation {
        alternate_text(out, i.to_string(), translation)
      }
    }
  }
  for attr in attrs {
    attr.write(out)
  }
  out.write_char('>')
  if self is Element(_, _, children) {
    for i, child in children {
      child.write(
        out,
        alternate=if alternate is None { None } else { Some(other_children[i]) },
      )
    }
    out.write_string("</")
    out.write_string(name)
    out.write_char('>')
  }
}

///|
fn el(tag : Tag, attrs~ : Array[Attr] = [], children : Array[Html]) -> Html {
  Element(tag, attrs, children)
}

///|
fn div(class_name : String, children : Array[Html]) -> Html {
  el(Div, attrs=[Class(class_name)], children)
}
