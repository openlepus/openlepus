///|
fn fields(rows : Array[(String, String)]) -> Array[View] {
  let values = []
  for item in rows {
    let (label, id) = item
    values.push(el(Dt, [Text(label)]))
    values.push(el(Dd, attrs=[Id(PlugField(id))], [Text("—")]))
  }
  values
}

///|
fn system_info(lang : @ui.Locale, plug~ : Bool) -> View {
  fn text(en : String, cn : String) {
    if lang is ZhCN {
      cn
    } else {
      en
    }
  }
  card("system-info", lang.text(Resources), "server", [
    el(P, [Text("OpenLepus OS")]),
    el(
      Dl,
      [
        ..if plug {
          fields([(text("Processor", "处理器"), "processor")])
        } else {
          [
            el(Dt, [Text(lang.text(Hostname))]),
            el(Dd, attrs=[Class("name")], [
              el(Span, attrs=[Id(Hostname), Dir("auto")], [Text("—")]),
              icon_button(
                Invoke(Copy),
                lang.text(Copy),
                icon=page_symbol("copy"),
                disabled=true,
              ),
            ]),
          ]
        },
        el(Dt, [Text(lang.text(HardwareInfo))]),
        el(Dd, attrs=[Id(HardwareInfo)], [Text("—")]),
        el(Dt, [Text(lang.text(KernelVersion))]),
        el(Dd, attrs=[Id(KernelInfo)], [Text("—")]),
        ..if plug {
          fields([("Flash", "flash"), ("ESP-IDF", "idf")])
        } else {
          []
        },
        el(Dt, [Text(lang.text(Uptime))]),
        el(Dd, attrs=[Id(Uptime)], [Text("—")]),
      ],
    ),
    el(Span, attrs=[Id(Notice), Role("status")], []),
    el(Details, attrs=[Id(Resources)], [
      el(Summary, [
        Text(
          if plug {
            text("Heap used", "堆内存已用")
          } else {
            lang.text(Memory)
          },
        ),
        el(Strong, attrs=[Id(Percent)], [Text("—")]),
        icon("chevron-down"),
      ]),
      div("capacity", [
        el(Span, attrs=[Id(Used)], [Text("—")]),
        Text(" / "),
        el(Span, attrs=[Id(Total)], [Text("—")]),
      ]),
      progress(Bar, lang.text(Usage)),
      el(
        Dl,
        [
          el(Dt, [Text(lang.text(Available))]),
          el(Dd, attrs=[Id(Available)], [Text("—")]),
          ..if plug {
            fields([
              (text("Minimum since ready", "就绪后最低可用"), "low"),
              (text("Largest free block", "最大连续空闲块"), "largest"),
            ])
          } else {
            []
          },
        ],
      ),
    ]),
  ])
}
