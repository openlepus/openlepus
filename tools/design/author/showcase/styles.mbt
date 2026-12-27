///|
using @spiro {type Style, type Element}

///|
let mobile : @spiro.Query = MaxWidth(Px(800))

///|
let muted : @spiro.Rule = Color(@tokens.secondary)

///|
let blue : @spiro.Rule = Color(@tokens.accent)

///|
let paper : @spiro.Rule = Background([Paint(@tokens.page)])

///|
let mono : @spiro.Rule = FontFamily([
  Named("SFMono-Regular"),
  Named("Liberation Mono"),
  Monospace,
])

///|
let edge : @spiro.Rule = Border([Px(1), Solid, Paint(@tokens.border)])

///|
let split : Style = [..@p.row, @p.between, @p.regular]

///|
let reset : Style = [
  Border([Zero]),
  Padding([Zero]),
  Background([Transparent]),
  Font([Inherit]),
  Inherit(Color),
  Cursor(Pointer),
]

///|
pub let bar : Style = [
  ..split,
  Position(Sticky),
  Top(Px(0)),
  ZIndex(Integer(5)),
  paper,
  @p.divider,
  Padding([Zero, Px(32)]),
  MinHeight(Px(68)),
  Media(mobile, [Padding([Zero, Px(12)]), MinHeight(Px(58))]),
]

///|
pub let brand : Style = [
  ..@p.row,
  Gap([Px(10)]),
  FontSize(Px(21)),
  FontWeight(730),
  LetterSpacing(Em(-0.04)),
  Child(Element::Svg, [Width(Px(31)), Height(Px(31))]),
  Media(mobile, [FontSize(Px(17)), @p.tight]),
  Media(MaxWidth(Px(355)), [
    FontSize(Px(15)),
    Child(Element::Svg, [Width(Px(22))]),
  ]),
]

///|
pub let version : Style = [
  ..@p.caption,
  mono,
  FontSize(Px(11)),
  @p.surface,
  BorderRadius([Px(6)]),
  Padding([Px(2), Px(7)]),
  Media(mobile, [Display(None)]),
]

///|
pub let tools : Style = [..@p.row, @p.regular, Media(mobile, [Gap([Zero])])]

///|
pub let tool : Style = [
  ..@p.control,
  muted,
  FontWeight(550),
  MinWidth(Px(@tokens.TOUCH)),
  JustifyContent(Center),
  Media(mobile, [Padding([Zero, Px(6)])]),
]

///|
pub let symbol : Style = [
  Width(Px(18)),
  Height(Px(18)),
  FlexShrink(Number(0)),
  Stroke(Paint(CurrentColor)),
  StrokeWidth([Number(1.7)]),
  StrokeLinecap(Round),
  StrokeLinejoin(Round),
  Fill(None),
]

///|
pub let grid : Style = [
  Display(Grid),
  GridTemplateColumns([Px(232), MinMax(Zero, Fr(1))]),
  MaxWidth(Px(1536)),
  Margin([Zero, Auto]),
  Media(mobile, [Display(Block)]),
]

///|
pub let rail : Style = [
  Position(Sticky),
  Top(Px(68)),
  Height(Calc(Vh(100) - Px(68))),
  Overflow([Auto]),
  BorderInlineEnd([Px(1), Solid, Paint(@tokens.border)]),
  Padding([Px(30), Px(18)]),
  Media(mobile, [
    Display(None),
    Position(Fixed),
    Top(Px(58)),
    Left(Px(0)),
    Width(Percent(100)),
    Height(Calc(Vh(100) - Px(58))),
    ZIndex(Integer(4)),
    paper,
  ]),
]

///|
pub let menu : Style = [
  Display(None),
  Media(mobile, [..@p.control, Padding([Zero, Px(13)])]),
]

///|
pub let group : Style = [
  ..@p.caption,
  FontSize(Px(12)),
  FontWeight(600),
  LetterSpacing(Em(0.06)),
  Margin([Px(28), Px(12), Px(8)]),
]

///|
pub let link : Style = [
  ..@p.control,
  Gap([Px(12)]),
  Color(@tokens.secondary),
  FontWeight(520),
  Margin([Px(3), Zero]),
  TextDecoration(None),
]

///|
pub let current : Style = [..@p.selected, FontWeight(640), Hover(@p.selected)]

///|
pub let content : Style = [
  MinWidth(Zero),
  Padding([Px(32), Clamp(Px(28), Vw(4), Px(64)), Px(110)]),
  Media(mobile, [Padding([Px(16), Px(12), Px(80)])]),
]

///|
pub let hero : Style = [
  Position(Relative),
  Overflow([Hidden]),
  BorderRadius([Px(18)]),
  Background([
    LinearGradient(Angle(Deg(112)), [
      Color(@tokens.surface),
      Color(@tokens.selected),
    ]),
  ]),
  Padding([Px(36)]),
  Media(mobile, [Padding([Px(22), Px(18)])]),
]

///|
pub let art : Style = [
  Position(Absolute),
  Top(Px(0)),
  Right(Px(0)),
  Height(Percent(100)),
  Width(Percent(48)),
  Media(mobile, [Display(None)]),
]

///|
pub let hero_text : Style = [
  Position(Relative),
  Width(Percent(60)),
  Media(mobile, [Width(Percent(100))]),
]

///|
pub let eyebrow : Style = [
  ..@p.row,
  @p.regular,
  blue,
  FontWeight(700),
  FontSize(Px(11)),
  LetterSpacing(Em(0.14)),
]

///|
pub let heading : Style = [
  FontSize(Clamp(Px(28), Vw(3), Px(42))),
  LetterSpacing(Em(-0.04)),
  FontWeight(730),
  Margin([Px(10), Zero, Px(8)]),
  LineHeight(Number(1.25)),
]

///|
pub let description : Style = [
  muted,
  FontSize(Px(15)),
  LineHeight(Number(1.7)),
  MaxWidth(Px(500)),
]

///|
pub let section : Style = [
  Margin([Px(36), Zero, Zero]),
  ScrollMarginTop(Px(90)),
  MinWidth(Zero),
]

///|
pub let section_head : Style = [
  ..split,
  Margin([Zero, Zero, Px(16)]),
  FlexWrap(Wrap),
]

///|
pub let title : Style = [
  ..@p.row,
  Gap([Px(10)]),
  FontSize(Px(21)),
  FontWeight(670),
  LetterSpacing(Em(-0.02)),
]

///|
pub let note : Style = [..@p.caption, FontWeight(450), LetterSpacing(Px(0))]

///|
pub let more : Style = [
  ..@p.control,
  blue,
  FontSize(Px(13)),
  Padding([Zero, Px(6)]),
]

///|
pub let swatches : Style = [
  Display(Grid),
  GridTemplateColumns([Repeat(5, [MinMax(Zero, Fr(1))])]),
  Gap([Px(14)]),
  Media(MaxWidth(Px(990)), [
    GridTemplateColumns([Repeat(3, [MinMax(Zero, Fr(1))])]),
  ]),
  Media(MaxWidth(Px(530)), [
    GridTemplateColumns([Repeat(2, [MinMax(Zero, Fr(1))])]),
    @p.regular,
  ]),
]

///|
pub let chip : Style = [
  Display(Block),
  TextAlign(Start),
  Padding([Zero]),
  Overflow([Hidden]),
  edge,
  BorderRadius([Px(@tokens.PANEL_RADIUS)]),
  @p.focus,
  Hover([BorderColor([@tokens.accent])]),
]

///|
pub let paint : Style = [
  Display(Block),
  Height(Clamp(Px(78), Vw(7.4), Px(112))),
  @p.divider,
]

///|
pub let chip_body : Style = [Display(Block), Padding([Px(12), Px(14)])]

///|
pub let chip_label : Style = [
  ..split,
  FontWeight(610),
  Descendant(symbol, [muted, Width(Px(15)), Height(Px(15))]),
]

///|
pub let value : Style = [
  Display(Block),
  mono,
  muted,
  FontSize(Px(14)),
  Margin([Px(5), Zero, Zero]),
]

///|
pub let accent : Style = [Background([Paint(@tokens.accent)])]

///|
pub let upload : Style = [Background([Paint(@tokens.upload)])]

///|
pub let positive : Style = [Background([Paint(@tokens.positive)])]

///|
pub let warning : Style = [Background([Paint(@tokens.warning)])]

///|
pub let danger : Style = [Background([Paint(@tokens.danger)])]

///|
pub let page : Style = [paper]

///|
pub let surface : Style = [@p.surface]

///|
pub let border : Style = [Background([Paint(@tokens.border)])]

///|
pub let secondary : Style = [Background([Paint(@tokens.secondary)])]

///|
pub let text : Style = [Background([Paint(@tokens.text)])]

///|
pub let selected : Style = [Background([Paint(@tokens.selected)])]

///|
pub let pair : Style = [
  Display(Grid),
  GridTemplateColumns([Repeat(2, [MinMax(Zero, Fr(1))])]),
  ColumnGap(Px(28)),
  Media(MaxWidth(Px(1024)), [Display(Block)]),
]

///|
pub let panel : Style = [
  ..@p.panel,
  Padding([Zero, Px(20)]),
  Media(mobile, [Padding([Zero, Px(12)])]),
]

///|
pub let sample : Style = [
  ..split,
  MinHeight(Px(71)),
  @p.divider,
  Padding([Px(8), Zero]),
  FlexWrap(Wrap),
]

///|
pub let metric : Style = [..@p.metric]

///|
pub let subhead : Style = [..@p.title]

///|
pub let body_text : Style = [..@p.body]

///|
pub let caption : Style = [..@p.caption]

///|
pub let code : Style = [mono, muted, FontSize(Px(14))]

///|
pub let scale : Style = [..@p.stack, Padding([Px(18), Zero]), Gap([Px(14)])]

///|
pub let measure : Style = [
  ..@p.row,
  Gap([Px(18)]),
  Child(Element::Span, [Width(Px(72))]),
]

///|
pub let ruler : Style = [
  Display(Block),
  Height(Px(12)),
  BorderRadius([Px(3)]),
  Background([Paint(@tokens.accent)]),
]

///|
pub let horizontal : Style = [..@p.row, FlexWrap(Wrap)]

///|
pub let vertical : Style = [..@p.stack]

///|
pub let demo : Style = [..@p.stack, ..@p.panel, @p.surface]

///|
pub let badges : Style = [..@p.row, FlexWrap(Wrap), @p.regular]

///|
pub let badge : Style = [
  ..@p.control,
  edge,
  paper,
  FontWeight(550),
  Hover(@p.selected),
]

///|
pub let good : Style = [@p.success]

///|
pub let warn : Style = [@p.warning]

///|
pub let bad : Style = [@p.danger]

///|
pub let toast : Style = [
  Position(Fixed),
  Bottom(Px(18)),
  Left(Percent(50)),
  Transform([TranslateX(Percent(-50))]),
  ZIndex(Integer(10)),
  Background([Paint(@tokens.text)]),
  Color(@tokens.page),
  Padding([Px(12), Px(20)]),
  BorderRadius([Px(12)]),
  WhiteSpace(Nowrap),
]

///|
pub let open_menu : Style = [Display(Block)]

///|
pub let space1 : Style = [Width(Px(@tokens.SPACE_1))]

///|
pub let space2 : Style = [Width(Px(@tokens.SPACE_2))]

///|
pub let space3 : Style = [Width(Px(@tokens.SPACE_3))]

///|
pub let space4 : Style = [Width(Px(@tokens.SPACE_4))]

///|
pub let space5 : Style = [Width(Px(@tokens.SPACE_5))]

///|
pub let space6 : Style = [Width(Px(@tokens.SPACE_6))]

///|
pub let radius : Style = [
  ..@p.row,
  @p.regular,
  Padding([Px(16), Zero]),
  ..@p.caption,
]

///|
pub let box : Style = [
  Width(Px(44)),
  Height(Px(36)),
  ..@p.selected,
  Border([Px(1), Solid, Paint(@tokens.accent)]),
  BorderRadius([Px(@tokens.CONTROL_RADIUS)]),
]

///|
pub let round_box : Style = [BorderRadius([Px(@tokens.PANEL_RADIUS)])]

///|
pub let snippet : Style = [
  ..@p.panel,
  mono,
  FontSize(Px(13)),
  WhiteSpace(PreLine),
  OverflowWrap(Anywhere),
  blue,
]

///|
pub let compact : Style = [@p.tight]

///|
pub let spaced : Style = [Gap([Px(@tokens.SECTION_GAP)])]

///|
pub let buttons : Style = [..@p.row, FlexWrap(Wrap), @p.regular]

///|
pub let nav_heading : Style = [ScrollMarginTop(Px(100))]

///|
pub let footer : Style = [
  ..split,
  ..@p.caption,
  Margin([Px(40), Zero, Zero]),
  FlexWrap(Wrap),
]

///|
pub let sheet : @spiro.Stylesheet = [
  Global(@spiro.universal(), [BoxSizing(BorderBox)]),
  Group([@spiro.tag(Body), @spiro.tag(H1), @spiro.tag(H2), @spiro.tag(P)], [
    Margin([Zero]),
  ]),
  Global(
    @spiro.tag(Body),
    [
      paper,
      ..@p.body,
      Font([
        Px(@tokens.BODY),
        LineHeight(Number(1.5)),
        Family([SystemUi, Named("Microsoft YaHei"), SansSerif]),
      ]),
      WebkitFontSmoothing(Antialiased),
    ],
  ),
  Global(@spiro.tag(Button), reset),
  Global(@spiro.tag(A), [@p.focus]),
  Include(bar),
  Include(brand),
  Include(version),
  Include(tools),
  Include(tool),
  Include(symbol),
  Include(grid),
  Include(rail),
  Include(menu),
  Include(open_menu),
  Include(group),
  Include(link),
  Include(content),
  Include(hero),
  Include(nav_heading),
  Include(art),
  Include(hero_text),
  Include(eyebrow),
  Include(heading),
  Include(description),
  Include(section),
  Include(section_head),
  Include(title),
  Include(note),
  Include(more),
  Include(swatches),
  Include(chip),
  Include(paint),
  Include(chip_body),
  Include(chip_label),
  Include(value),
  Include(accent),
  Include(upload),
  Include(positive),
  Include(warning),
  Include(danger),
  Include(page),
  Include(surface),
  Include(border),
  Include(secondary),
  Include(text),
  Include(selected),
  Include(pair),
  Include(panel),
  Include(sample),
  Include(metric),
  Include(subhead),
  Include(body_text),
  Include(caption),
  Include(code),
  Include(scale),
  Include(measure),
  Include(ruler),
  Include(horizontal),
  Include(vertical),
  Include(demo),
  Include(badges),
  Include(badge),
  Include(good),
  Include(warn),
  Include(bad),
  Include(toast),
  Include(space1),
  Include(space2),
  Include(space3),
  Include(space4),
  Include(space5),
  Include(space6),
  Include(radius),
  Include(box),
  Include(round_box),
  Include(snippet),
  Include(compact),
  Include(spaced),
  Include(buttons),
  Include(footer),
  Include(current),
  Global(@spiro.attr("hidden"), [Display(None)]),
]
