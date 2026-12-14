///|
fn update_card(lang : @ui.Locale) -> Html {
  div("card ports leases settings", [
    div("row", [
      network_heading(lang.text(Update), "M4 16v4h16v-4 M12 16V4 M6 10l6-6 6 6"),
      el(Span, attrs=[Id(Release)], [Text(lang.text(VersionLoading))]),
      editor_toggle(lang, System, lang.text(Update)),
    ]),
    el(Span, attrs=[Id(Maintenance), Role("status")], []),
    el(Div, attrs=[Id(Panel(System)), Class("editor")], [
      el(Span, attrs=[Id(UpdateHint)], [Text(lang.text(UpdateInfo))]),
      image_picker(lang),
      div("actions", [
        el(Button, attrs=[Id(Firmware(Install)), Type("button"), Disabled], [
          Text(lang.text(Install)),
        ]),
        el(Button, attrs=[Id(Accept), Type("button"), Disabled], [
          Text(lang.text(Accept)),
        ]),
      ]),
      div("actions", [
        el(Button, attrs=[Id(ShowReset), Type("button"), Disabled], [
          Text(lang.text(Reset)),
        ]),
        el(Span, attrs=[Id(Firmware(UpdateResult)), Role("status")], []),
      ]),
      el(Div, attrs=[Id(ResetForm), Class("editor")], [
        el(Label, [
          Text(lang.text(ResetInfo)),
          Void(Input, [Id(ResetText), Type("text")]),
        ]),
        div("actions", [
          el(Button, attrs=[Id(DoReset), Type("button"), Disabled], [
            Text(lang.text(Erase)),
          ]),
          el(Button, attrs=[Id(CancelReset), Type("button")], [
            Text(lang.text(Cancel)),
          ]),
        ]),
      ]),
    ]),
  ])
}

///|
fn image_picker(lang : @ui.Locale) -> Html {
  div("transfer", [
    el(Label, attrs=[Class("file-picker")], [
      el(Span, attrs=[Id(Firmware(Filename))], [Text(lang.text(ChooseFile))]),
      Void(Input, [
        Type("file"),
        Id(Firmware(Bundle)),
        Disabled,
        Required,
        AriaLabel(lang.text(Bundle)),
      ]),
    ]),
    el(Span, attrs=[Id(Firmware(ImageInfo))], []),
    el(
      Progress,
      attrs=[
        Id(Firmware(UploadProgress)),
        Hidden,
        AriaLabel(if lang == En { "Upload" } else { "上传进度" }),
      ],
      [],
    ),
  ])
}
