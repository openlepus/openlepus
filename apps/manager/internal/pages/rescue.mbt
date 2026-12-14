///|
/// Render at build time so the firmware needs no DOM, filesystem or UI runtime.
pub fn rescue_page(
  lang : @ui.Locale,
  media : @rescue.Media,
  writable~ : Bool = false,
) -> String {
  let en = lang == En
  let action = if writable { media.action() } else { None }
  let title = if en { "Pre-boot recovery" } else { "启动前救援" }
  let (path, label) = if en {
    ("/", "简体中文")
  } else {
    ("/en", "English")
  }
  let note = lang.media_note(media, writable~)
  // A full read can make installation available without reloading the page.
  // Template contents are inert until the device publishes the result.
  let offer = if writable && media == Unverified {
    Some(@rescue.Install)
  } else {
    action
  }
  let rows : Array[Html] = []
  for
    pair in [
      (if en { "Firmware" } else { "启动固件" }, "U-Boot · ARM64"),
      (if en { "Network" } else { "网络接口" }, "VirtIO · SNP + lwIP"),
      (if en { "Device address" } else { "设备地址" }, "10.0.2.15"),
    ] {
    rows.push(div("row", [el(Dt, [Text(pair.0)]), el(Dd, [Text(pair.1)])]))
  }
  let style = StringBuilder()
  let rules : Array[Rule] = [
    theme_rules()[0],
    Style("*", [BoxSizing("border-box")]),
    Style("body", [
      Margin(Auto),
      Width(Computed("min(560px, 91%)")),
      Background(Token(Page)),
      Color(Token(Text)),
      Font("15px/1.55 system-ui,sans-serif"),
    ]),
    Style("header,.brand,.row", [
      Display(Flex),
      AlignItems("center"),
      JustifyContent(SpaceBetween),
      Gap(Px(10)),
    ]),
    Style("header", [Height(Px(80))]),
    Style(".brand", [FontWeight(700), FontSize(Px(19))]),
    Style("button", [
      MarginTop(Px(14)),
      Font("inherit"),
      Color(Token(Surface)),
      Background(Token(Accent)),
      Border("0"),
      BorderRadius(Px(8)),
      Padding(Spacing([9, 14])),
      Cursor(Pointer),
    ]),
    Style("a", [Color(Token(Accent)), Padding(Spacing([10, 0]))]),
    Style("main", [
      Background(Token(Surface)),
      Border("1px solid var(--border)"),
      BorderRadius(Px(16)),
      Overflow("hidden"),
    ]),
    Style("section,dl,p", [Margin(Px(0)), Padding(Px(20))]),
    Style("h1", [Margin(Spacing([6, 0, 0])), FontSize(Px(26)), LineHeight(1.25)]),
    Style("strong", [Color(Token(Accent)), FontSize(Px(14))]),
    Style("dl", [PaddingTop(Px(0))]),
    Style(".row", [
      BorderTop("1px solid var(--border)"),
      Padding(Spacing([12, 0])),
    ]),
    Style("dt,p", [Color(Token(Sub))]),
    Style("dd", [Margin(Px(0)), FontWeight(600)]),
    Style("p", [Background(Token(Soft)), FontSize(Px(14))]),
    MaxWidth(480, [
      Style("header", [Height(Px(64))]),
      Style("section,dl,p", [Padding(Px(14))]),
      Style("dl", [PaddingTop(Px(0))]),
      Style("h1", [FontSize(Px(22))]),
    ]),
  ]
  if offer is Some(_) {
    rules.append(transfer_rules())
    rules.append([
      Style(".operation", [
        Display(Grid),
        Gap(Px(12)),
        BorderTop("1px solid var(--border)"),
      ]),
      Style("#approval", [
        Width(Percent(100)),
        Padding(Px(10)),
        Border("1px solid var(--border)"),
        BorderRadius(Px(8)),
        Font("inherit"),
        Color(Token(Text)),
        Background(Token(Soft)),
      ]),
      Style("button", [Margin(Px(0))]),
      Style("button:disabled", [Opacity(0.6), Cursor(Default)]),
      Style("#update-result:empty", [Display(None)]),
    ])
  }
  for rule in rules {
    rule.write(style)
  }
  let page = el(Html, attrs=[Lang(lang.tag())], [
    el(Head, [
      Void(Meta, [Charset("utf-8")]),
      Void(Meta, [
        Name("viewport"),
        Content("width=device-width, initial-scale=1"),
      ]),
      Void(Link, [Rel("icon"), Href("data:,")]),
      el(Title, [Text("OpenLepus OS · " + title)]),
      el(Style, [Text(style.to_string())]),
      el(Script, attrs=[Type("module"), Src("/diagnostics.js")], []),
    ]),
    el(Body, [
      el(Header, [
        brand(),
        el(A, attrs=[Href(path), Id(Language)], [Text(label)]),
      ]),
      el(Main, [
        el(Section, [
          el(Strong, [Text(title)]),
          el(H1, attrs=[DataState(media.code())], [Text(lang.media_text(media))]),
          el(
            Span,
            attrs=[Id(Firmware(Activity)), Role("status"), DataState("loading")],
            [],
          ),
          if media == Unverified {
            el(
              Form,
              attrs=[
                Method("post"),
                Action(if en { "/en/check" } else { "/check" }),
              ],
              [
                el(Button, attrs=[Type("submit"), Id(Firmware(Check))], [
                  Text(
                    if en {
                      "Check entire disk"
                    } else {
                      "检查是否为空盘"
                    },
                  ),
                ]),
              ],
            )
          } else {
            Text("")
          },
        ]),
        el(Dl, rows),
        el(P, attrs=[Id(Firmware(MediaNote))], [Text(note)]),
        if offer is None {
          Text("")
        } else {
          let repair = offer is Some(Repair)
          let operation = el(
            Section,
            attrs=[
              Class("operation"),
              Id(Firmware(if repair { Repair } else { Provision })),
            ],
            [
              image_picker(lang),
              el(Label, [
                Text(
                  if en {
                    "Device authorization code"
                  } else {
                    "设备授权码"
                  },
                ),
                Void(Input, [
                  Type("password"),
                  Id(Firmware(Approval)),
                  Required,
                  Disabled,
                ]),
              ]),
              el(Label, [
                Void(Input, [Type("checkbox"), Id(Firmware(Approve)), Disabled]),
                Text(
                  if en {
                    " I authorize this disk write and restart."
                  } else {
                    " 我确认写入此磁盘并重启设备。"
                  },
                ),
              ]),
              el(
                Button,
                attrs=[Id(Firmware(Install)), Type("button"), Disabled],
                [
                  Text(
                    if repair {
                      if en {
                        "Repair and restart"
                      } else {
                        "修复并重启"
                      }
                    } else {
                      lang.text(Install)
                    },
                  ),
                ],
              ),
              el(Span, attrs=[Id(Firmware(UpdateResult)), Role("status")], []),
            ],
          )
          if media == Unverified {
            el(Template, attrs=[Id(Firmware(InstallTemplate))], [operation])
          } else {
            operation
          }
        },
      ]),
    ]),
  ])
  let out = StringBuilder()
  out.write_string("<!doctype html>")
  page.write(out)
  out.to_string()
}
