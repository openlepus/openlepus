///|
fn update_card(lang : @ui.Locale, tf~ : Bool) -> Html {
  let heading = lang.text(if tf { TfActions } else { Update })
  div(
    "card settings",
    [
      div("row", [
        network_heading(heading, "upload", editor=System),
        editor_toggle(lang, System, heading),
      ]),
      ..if tf {
        []
      } else {
        [el(Span, attrs=[Id(Release)], [Text(lang.text(VersionLoading))])]
      },
      el(Span, attrs=[Id(RestartResult), Role("status")], []),
      el(
        Div,
        attrs=[
          Id(Panel(System)),
          Class("editor"),
          Tabindex(-1),
          AriaLabelledby([EditorTitle(System)]),
        ],
        [
          ..if tf {
            []
          } else {
            [
              el(Span, attrs=[Id(UpdateHint)], [Text(lang.text(UpdateInfo))]),
              el(Button, attrs=[Id(DiskSample), Type("button")], [
                Text(lang.text(DiskSample)),
              ]),
              el(P, attrs=[Id(DiskResult), Role("status")], []),
              image_picker(lang),
              div("actions", [
                el(
                  Button,
                  attrs=[Id(Firmware(Install)), Type("button"), Disabled],
                  [Text(lang.text(Install))],
                ),
                el(Button, attrs=[Id(Accept), Type("button"), Disabled], [
                  Text(lang.text(Accept)),
                ]),
              ]),
            ]
          },
          div("actions", [
            el(Button, attrs=[Id(ShowRestart), Type("button"), Disabled], [
              Text(lang.text(RestartAction)),
            ]),
            el(Button, attrs=[Id(ShowReset), Type("button"), Disabled], [
              Text(lang.text(Reset)),
            ]),
            el(Span, attrs=[Id(Firmware(UpdateResult)), Role("status")], []),
          ]),
          el(Div, attrs=[Id(RestartForm), Class("editor")], [
            el(P, [Text(lang.text(RestartInfo))]),
            div("actions", [
              el(Button, attrs=[Id(DoRestart), Type("button"), Disabled], [
                Text(lang.text(ConfirmRestart)),
              ]),
              el(Button, attrs=[Id(CancelRestart), Type("button")], [
                Text(lang.text(Cancel)),
              ]),
            ]),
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
          operation_steps(System),
        ],
      ),
    ],
  )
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
        AriaLabel(lang.text(UploadBar)),
      ],
      [],
    ),
  ])
}

///|
fn write_progress(lang : @ui.Locale) -> Html {
  el(
    Progress,
    attrs=[Id(Firmware(WriteProgress)), Hidden, AriaLabel(lang.text(WriteBar))],
    [],
  )
}
