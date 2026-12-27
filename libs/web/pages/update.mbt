///|
fn update_card(lang : @ui.Locale, tf~ : Bool) -> View {
  let heading = lang.text(if tf { TfActions } else { Update })
  @view.settings_panel([
    settings_heading(lang, System, heading, "upload", toggle=heading),
    @view.reading(Release, placeholder=lang.text(VersionLoading)),
    @view.feedback(RestartResult, inline=true),
    @view.editor_panel(
      Panel(System),
      labelled_by=EditorTitle(System),
      [
        ..if tf {
          []
        } else {
          install_controls(lang)
        },
        @view.actions([
          @view.button(ShowRestart, lang.text(RestartAction), disabled=true),
          @view.button(ShowReset, lang.text(Reset), disabled=true),
          @view.feedback(Firmware(UpdateResult), inline=true),
        ]),
        @view.confirmation(
          RestartForm,
          Message(lang.text(RestartInfo)),
          confirm=(DoRestart, lang.text(ConfirmRestart)),
          cancel=(CancelRestart, lang.text(Cancel)),
        ),
        @view.confirmation(
          ResetForm,
          TextEntry(ResetText, lang.text(ResetInfo)),
          confirm=(DoReset, lang.text(Erase)),
          cancel=(CancelReset, lang.text(Cancel)),
        ),
        operation_steps(System),
      ],
    ),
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
    node(@view.progress(Firmware(UploadProgress), lang.text(UploadBar))),
  ])
}

///|
fn write_progress(lang : @ui.Locale) -> Html {
  node(@view.progress(Firmware(WriteProgress), lang.text(WriteBar)))
}

///|
fn install_controls(lang : @ui.Locale) -> Array[View] {
  [
    @view.reading(UpdateHint, placeholder=lang.text(UpdateInfo)),
    @view.button(DiskSample, lang.text(DiskSample)),
    @view.feedback(DiskResult),
    @view.from_node(image_picker(lang)),
    @view.actions([
      @view.button(Firmware(Install), lang.text(Install), disabled=true),
      @view.button(Accept, lang.text(Accept), disabled=true),
    ]),
  ]
}
