///|
let transfer_rules : @css.Stylesheet = [
  Global(@css.class_name("transfer"), [
    Display(Grid),
    Gap([Px(6)]),
    MinWidth(Px(0)),
    OverflowWrap(Anywhere),
  ]),
  Global(@css.id("image-info"), [@design.caption, Color(Var(@design.c_sub))]),
  Group([@css.id("upload-progress"), @css.id("bundle")], [
    Width(Percent(100)),
    MinWidth(Px(0)),
  ]),
  Global(@css.class_name("file-picker"), [
    Position(Relative),
    Padding([Px(10)]),
    @design.control_height,
    Border([Px(1), Solid, Var(@design.c_control)]),
    @design.control_radius,
    MinWidth(Px(0)),
  ]),
  Global(@css.id("bundle"), [
    Position(Absolute),
    Inset(Px(0)),
    Height(Percent(100)),
    Opacity(Number(0)),
    Cursor(Pointer),
  ]),
  Global(@css.id("bundle").disabled(), [Cursor(Default)]),
]
