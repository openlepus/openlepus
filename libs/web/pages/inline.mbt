///|
/// A build owns the class namespace. Reuse style objects by identity so
/// selector references survive lowering. CSS merges adjacent equal bodies.
priv struct Styles {
  optimize : Bool
  entries : Array[(String, String, @css.Style)]
}

///|
fn Styles::intern(self : Styles, style : @css.Style) -> String {
  for entry in self.entries {
    if physical_equal(entry.2, style) {
      return entry.1
    }
  }
  let prefix = if self.optimize { "u" } else { "ui-inline-" }
  let name = prefix + self.entries.length().to_string()
  self.entries.push((name, name, style))
  name
}

///|
fn Styles::resolve(self : Styles, attrs : Array[Attr]) -> Array[Attr] {
  guard attrs.any(a => a is Inline(_)) else { return attrs }
  let position = attrs
    .iter()
    .take_while(a => !(a is Inline(_) || a is Class(_)))
    .count()
  let classes = []
  let result = []
  let rules : Array[@css.Style] = []
  for attr in attrs {
    match attr {
      Class(name) => classes.push(name)
      Inline(style) => rules.push(style)
      _ => result.push(attr)
    }
  }
  let style = if rules.length() == 1 { rules[0] } else { rules.flatten() }
  if !style.is_empty() {
    classes.push(self.intern(style))
  }
  if !classes.is_empty() {
    result.insert(position, Class(classes.join(" ")))
  }
  result
}

///|
fn Html::lower(self : Html, styles : Styles) -> Html {
  match self {
    Text(_) | Sheet(_) => self
    Void(tag, attrs) => Void(tag, styles.resolve(attrs))
    Element(tag, attrs, children) =>
      Element(
        tag,
        styles.resolve(attrs),
        children.map(node => node.lower(styles)),
      )
  }
}

///|
fn Html::to_html(self : Html, alternate : Html) -> String {
  let out = StringBuilder()
  out.write_string("<!doctype html>")
  self.write(out, alternate=Some(alternate))
  out.to_string()
}
