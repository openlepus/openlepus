///|
/// Styles are authored in this package. Selectors and compound expressions
/// are trusted constants and never come from readings or HTTP parameters.
priv enum Length {
  Px(Int32)
  Percent(Double)
  Auto
  Spacing(Array[Int32])
  Computed(String)
}

///|
fn Length::css(self : Length) -> String {
  match self {
    Px(n) => "\{n}px"
    Percent(n) => "\{n}%"
    Auto => "auto"
    Spacing(values) => values.map(n => "\{n}px").join(" ")
    Computed(expr) => expr
  }
}

///|
priv enum Paint {
  Token(ThemeToken)
  Literal(String)
}

///|
fn Paint::css(self : Paint) -> String {
  match self {
    Token(token) => "var(--\{token.css()})"
    Literal(expr) => expr
  }
}

///|
priv enum ThemeToken {
  Page
  Surface
  Text
  Sub
  Muted
  Border
  Grid
  Soft
  Accent
  Track
  Dots
  Glow
  Warn
  Negative
  Positive
  Secondary
  Control
}

///|
fn ThemeToken::css(self : ThemeToken) -> String {
  match self {
    Page => "page"
    Surface => "surface"
    Text => "text"
    Sub => "sub"
    Muted => "muted"
    Border => "border"
    Grid => "grid"
    Soft => "soft"
    Accent => "accent"
    Track => "track"
    Dots => "dots"
    Glow => "glow"
    Warn => "warn"
    Negative => "negative"
    Positive => "positive"
    Secondary => "secondary"
    Control => "control"
  }
}

///|
priv enum DisplayMode {
  Flex
  Grid
  Block
  None
}

///|
fn DisplayMode::css(self : DisplayMode) -> String {
  match self {
    Flex => "flex"
    Grid => "grid"
    Block => "block"
    None => "none"
  }
}

///|
priv enum PositionMode {
  Relative
  Absolute
  Fixed
  Sticky
}

///|
fn PositionMode::css(self : PositionMode) -> String {
  match self {
    Relative => "relative"
    Absolute => "absolute"
    Fixed => "fixed"
    Sticky => "sticky"
  }
}

///|
priv enum CursorMode {
  Pointer
  Default
  Crosshair
}

///|
fn CursorMode::css(self : CursorMode) -> String {
  match self {
    Pointer => "pointer"
    Default => "default"
    Crosshair => "crosshair"
  }
}

///|
priv enum Justify {
  SpaceBetween
  Center
}

///|
fn Justify::css(self : Justify) -> String {
  match self {
    SpaceBetween => "space-between"
    Center => "center"
  }
}

///|
priv enum Declaration {
  Variable(ThemeToken, String)
  ColorScheme(String)
  BoxSizing(String)
  Margin(Length)
  Background(Paint)
  Color(Paint)
  Font(String)
  FontVariantNumeric(String)
  WebkitFontSmoothing(String)
  Width(Length)
  BorderBottom(String)
  Height(Length)
  MaxHeight(Length)
  Display(DisplayMode)
  AlignItems(String)
  JustifyContent(Justify)
  Gap(Length)
  FontSize(Length)
  FontWeight(Int32)
  LetterSpacing(Length)
  Filter(String)
  Stroke(Paint)
  Fill(String)
  StrokeWidth(Double)
  StrokeLinecap(String)
  StrokeLinejoin(String)
  FlexShrink(Int32)
  Padding(Length)
  Border(String)
  BorderRadius(Length)
  Cursor(CursorMode)
  Transition(String)
  Outline(String)
  OutlineOffset(Length)
  Opacity(Double)
  Transform(String)
  FlexWrap(String)
  GridTemplateColumns(String)
  GridTemplateRows(String)
  GridRow(String)
  PaddingBottom(Length)
  BoxShadow(Paint)
  MinWidth(Length)
  Isolation(String)
  Position(PositionMode)
  Overflow(String)
  Content(String)
  Inset(Length)
  ZIndex(Int32)
  MaskImage(String)
  Top(Length)
  Right(Length)
  Left(Length)
  MarginTop(Length)
  LineHeight(Double)
  WhiteSpace(String)
  OverflowWrap(String)
  AnchorName(String)
  PositionAnchor(String)
  AspectRatio(Double)
  FlexDirection(String)
  MarginBottom(Length)
  Flex(Int32)
  PaddingTop(Length)
  TextAlign(String)
  GridColumn(String)
  MinHeight(Length)
  PointerEvents(String)
  BorderTop(String)
  BorderTopStyle(String)
  TouchAction(String)
  InsetBlock(Length)
  BorderLeft(String)
  MarginRight(Length)
  ColumnGap(Length)
  MarginInline(Length)
  BorderInlineStart(String)
  PaddingInlineStart(Length)
  ScrollMarginTop(Length)
  ListStyle(String)
  AccentColor(Paint)
  Order(Int32)
}

///|
fn Declaration::write(self : Declaration, out : StringBuilder) -> Unit {
  let (key, value) = match self {
    Variable(token, v) => ("--" + token.css(), v)
    ColorScheme(v) => ("color-scheme", v)
    BoxSizing(v) => ("box-sizing", v)
    Margin(v) => ("margin", v.css())
    Background(v) => ("background", v.css())
    Color(v) => ("color", v.css())
    Font(v) => ("font", v)
    FontVariantNumeric(v) => ("font-variant-numeric", v)
    WebkitFontSmoothing(v) => ("-webkit-font-smoothing", v)
    Width(v) => ("width", v.css())
    BorderBottom(v) => ("border-bottom", v)
    Height(v) => ("height", v.css())
    MaxHeight(v) => ("max-height", v.css())
    Display(v) => ("display", v.css())
    AlignItems(v) => ("align-items", v)
    JustifyContent(v) => ("justify-content", v.css())
    Gap(v) => ("gap", v.css())
    FontSize(v) => ("font-size", v.css())
    FontWeight(v) => ("font-weight", v.to_string())
    LetterSpacing(v) => ("letter-spacing", v.css())
    Filter(v) => ("filter", v)
    Stroke(v) => ("stroke", v.css())
    Fill(v) => ("fill", v)
    StrokeWidth(v) => ("stroke-width", v.to_string())
    StrokeLinecap(v) => ("stroke-linecap", v)
    StrokeLinejoin(v) => ("stroke-linejoin", v)
    FlexShrink(v) => ("flex-shrink", v.to_string())
    Padding(v) => ("padding", v.css())
    Border(v) => ("border", v)
    BorderRadius(v) => ("border-radius", v.css())
    Cursor(v) => ("cursor", v.css())
    Transition(v) => ("transition", v)
    Outline(v) => ("outline", v)
    OutlineOffset(v) => ("outline-offset", v.css())
    Opacity(v) => ("opacity", v.to_string())
    Transform(v) => ("transform", v)
    FlexWrap(v) => ("flex-wrap", v)
    GridTemplateColumns(v) => ("grid-template-columns", v)
    GridTemplateRows(v) => ("grid-template-rows", v)
    GridRow(v) => ("grid-row", v)
    PaddingBottom(v) => ("padding-bottom", v.css())
    BoxShadow(v) => ("box-shadow", v.css())
    MinWidth(v) => ("min-width", v.css())
    Isolation(v) => ("isolation", v)
    Position(v) => ("position", v.css())
    Overflow(v) => ("overflow", v)
    Content(v) => ("content", v)
    Inset(v) => ("inset", v.css())
    ZIndex(v) => ("z-index", v.to_string())
    MaskImage(v) => ("mask-image", v)
    Top(v) => ("top", v.css())
    Right(v) => ("right", v.css())
    Left(v) => ("left", v.css())
    MarginTop(v) => ("margin-top", v.css())
    LineHeight(v) => ("line-height", v.to_string())
    WhiteSpace(v) => ("white-space", v)
    OverflowWrap(v) => ("overflow-wrap", v)
    AnchorName(v) => ("anchor-name", v)
    PositionAnchor(v) => ("position-anchor", v)
    AspectRatio(v) => ("aspect-ratio", v.to_string())
    FlexDirection(v) => ("flex-direction", v)
    MarginBottom(v) => ("margin-bottom", v.css())
    Flex(v) => ("flex", v.to_string())
    PaddingTop(v) => ("padding-top", v.css())
    TextAlign(v) => ("text-align", v)
    GridColumn(v) => ("grid-column", v)
    MinHeight(v) => ("min-height", v.css())
    PointerEvents(v) => ("pointer-events", v)
    BorderTop(v) => ("border-top", v)
    BorderTopStyle(v) => ("border-top-style", v)
    TouchAction(v) => ("touch-action", v)
    InsetBlock(v) => ("inset-block", v.css())
    BorderLeft(v) => ("border-left", v)
    MarginRight(v) => ("margin-right", v.css())
    ColumnGap(v) => ("column-gap", v.css())
    MarginInline(v) => ("margin-inline", v.css())
    BorderInlineStart(v) => ("border-inline-start", v)
    PaddingInlineStart(v) => ("padding-inline-start", v.css())
    ScrollMarginTop(v) => ("scroll-margin-top", v.css())
    ListStyle(v) => ("list-style", v)
    AccentColor(v) => ("accent-color", v.css())
    Order(v) => ("order", v.to_string())
  }
  out.write_string(key)
  out.write_char(':')
  out.write_string(value)
  out.write_char(';')
}

///|
priv enum Rule {
  Style(String, Array[Declaration])
  MaxWidth(Int32, Array[Rule])
  MotionAllowed(Array[Rule])
  DarkScheme(Array[Rule])
}

///|
fn Rule::write(self : Rule, out : StringBuilder) -> Unit {
  match self {
    Style(selector, declarations) => {
      out.write_string(selector)
      out.write_char('{')
      for d in declarations {
        d.write(out)
      }
    }
    MaxWidth(px, rules) => {
      out.write_string("@media (max-width: \{px}px){")
      for rule in rules {
        rule.write(out)
      }
    }
    MotionAllowed(rules) => {
      out.write_string("@media (prefers-reduced-motion: no-preference){")
      for rule in rules {
        rule.write(out)
      }
    }
    DarkScheme(rules) => {
      out.write_string("@media (prefers-color-scheme: dark){")
      for rule in rules {
        rule.write(out)
      }
    }
  }
  out.write_char('}')
}
