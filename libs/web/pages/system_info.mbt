///|
fn system_info(
  lang : @ui.Locale,
  identity~ : Array[View],
  platform~ : Array[View] = [],
  memory_title~ : String,
  memory_details~ : Array[View] = [],
) -> View {
  card("system-info", lang.text(Resources), "server", [
    el(P, [Text("OpenLepus Router")]),
    el(
      Dl,
      [
        ..identity,
        el(Dt, [Text(lang.text(HardwareInfo))]),
        el(Dd, attrs=[Id(HardwareInfo)], [Text("—")]),
        el(Dt, [Text(lang.text(KernelVersion))]),
        el(Dd, attrs=[Id(KernelInfo)], [Text("—")]),
        ..platform,
        el(Dt, [Text(lang.text(Uptime))]),
        el(Dd, attrs=[Id(Uptime)], [Text("—")]),
      ],
    ),
    el(Span, attrs=[Id(Notice), Role("status")], []),
    el(Details, attrs=[Id(Resources)], [
      el(Summary, [
        Text(memory_title),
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
          ..memory_details,
        ],
      ),
    ]),
  ])
}
