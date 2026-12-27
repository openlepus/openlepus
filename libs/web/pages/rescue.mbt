///|
/// Render at build time so the firmware needs no DOM, filesystem or UI runtime.
pub fn rescue_page(
  lang : @ui.Locale,
  media : @rescue.Media,
  writable~ : Bool = false,
  platform~ : @rescue.Platform = Uefi,
) -> String {
  let media = if platform.block_io() {
    media
  } else {
    @rescue.Media::Unavailable
  }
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
  let boot = match platform {
    Uefi => ("uefi", "UEFI · ARM64")
    StandaloneUBoot => ("uboot", "U-Boot · ARM64")
  }
  let network = match platform.network() {
    SimpleNetworkProtocol => ("snp", "SNP + lwIP")
    RawEthernet => ("ethernet", "Ethernet + lwIP")
  }
  for
    (key, (code, value)) in [
      (if en { "Firmware" } else { "启动固件" }, boot),
      (if en { "Network" } else { "网络接口" }, network),
      (
        if en {
          "Device address"
        } else {
          "设备地址"
        },
        ("address", "10.0.2.15"),
      ),
    ] {
    rows.push(
      div("row", [
        el(Dt, [Text(key)]),
        el(Dd, attrs=[DataState(code)], [Text(value)]),
      ]),
    )
  }
  let style = rescue_styles(offer is Some(_))
  let page = el(Html, attrs=[Lang(lang.tag())], [
    el(
      Head,
      [
        Void(Meta, [Charset("utf-8")]),
        Void(Meta, [
          Name("viewport"),
          Content("width=device-width, initial-scale=1"),
        ]),
        Void(Link, [Rel("icon"), Href("data:,")]),
        el(Title, [Text("OpenLepus OS · " + title)]),
        Sheet(style),
        Void(Meta, [Name("ui-wasm-main"), Content("/diagnostics.wasm")]),
        ..if writable {
          [
            @html.Node::Void(Meta, [
              Name("ui-wasm-recovery"),
              Content("/recovery.wasm"),
            ]),
          ]
        } else {
          []
        },
        el(Script, attrs=[Type("module"), Src("/diagnostics.js")], []),
      ],
    ),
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
          el(
            A,
            attrs=[Href("https://router.local/"), Rel("noreferrer"), Hidden],
            [Text("https://router.local")],
          ),
          write_progress(lang),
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
  page.write(out, identify=@ui.Element::id, colors=@design.colors)
  out.to_string()
}
