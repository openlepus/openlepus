///|
/// Keep the disclosure native so refreshes preserve focus and open state.
fn network_panel(
  attrs~ : Array[Attribute],
  summary~ : Array[View],
  body~ : Array[View],
) -> View {
  el(Details, attrs~, [el(Summary, [..summary, icon("chevron-down")]), ..body])
}

///|
fn dns_panel(
  attrs~ : Array[Attribute],
  summary~ : Array[View],
  metrics~ : Array[(String, @ui.Element, Bool)],
  period? : View,
  placeholder~ : String = "",
) -> View {
  let rows = []
  for (label, id, upstream) in metrics {
    let attrs = if upstream { [Attribute::Class("upstream")] } else { [] }
    rows.push(el(Dt, attrs~, [Text(label)]))
    rows.push(
      el(
        Dd,
        attrs=[Id(id), ..attrs],
        if placeholder.is_empty() {
          []
        } else {
          [Text(placeholder)]
        },
      ),
    )
  }
  network_panel(
    attrs~,
    summary~,
    body=[..if period is Some(note) { [note] } else { [] }, el(Dl, rows)],
  )
}

///|
/// Both service adapters populate the same four text cells. Only the
/// router paginates. The AP has at most four rows.
fn dhcp_leases(
  lang : @ui.Locale,
  expandable~ : Bool,
  before~ : Array[View],
) -> Array[View] {
  let t = key => lang.text(key)
  [
    ..before,
    el(Span, attrs=[Id(LeaseEmpty)], [Text(t(Reading))]),
    el(Ul, attrs=[Id(Leases)], []),
    ..if expandable {
      [
        el(
          Button,
          attrs=[
            Id(LeaseToggle),
            Type("button"),
            AriaControls(Leases),
            AriaExpanded(false),
          ],
          [Text(t(ShowAll))],
        ),
      ]
    } else {
      []
    },
    el(Template, attrs=[Id(LeaseRow)], [
      el(Li, [
        el(Strong, attrs=[Dir("auto")], []),
        el(Span, attrs=[Dir("ltr")], []),
        el(Span, attrs=[Dir("ltr")], []),
        el(Span, []),
      ]),
    ]),
  ]
}
