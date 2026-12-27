///|
fn update_card(lang : @ui.Locale, tf~ : Bool) -> View {
  let t = key => lang.text(key)
  let heading = t(if tf { TfActions } else { Update })
  settings_panel([
    settings_heading(lang, System, heading, "upload", toggle=heading),
    reading(Release, placeholder=t(VersionLoading)),
    feedback(RestartResult),
    editor_panel(
      Panel(System),
      labelled_by=EditorTitle(System),
      [
        ..if tf {
          []
        } else {
          install_controls(lang)
        },
        actions([
          button(ShowRestart, t(RestartAction), disabled=true),
          button(ShowReset, t(Reset), disabled=true),
          feedback(Firmware(UpdateResult)),
        ]),
        confirmation(
          RestartForm,
          Message(t(RestartInfo)),
          confirm=(DoRestart, t(ConfirmRestart)),
          cancel=(CancelRestart, t(Cancel)),
        ),
        confirmation(
          ResetForm,
          TextEntry(ResetText, t(ResetInfo)),
          confirm=(DoReset, t(Erase)),
          cancel=(CancelReset, t(Cancel)),
        ),
        operation_steps(System),
      ],
    ),
  ])
}

///|
fn image_picker(lang : @ui.Locale) -> View {
  let t = key => lang.text(key)
  @panels.upload
  .map(id => @ui.Element::Firmware(id))
  .view(
    t(Bundle),
    hint=t(DropUpdate),
    filename=t(ChooseFile),
    progress=t(UploadBar),
    disabled=true,
    required=true,
  )
}

///|
fn write_progress(lang : @ui.Locale) -> View {
  progress(Firmware(WriteProgress), lang.text(WriteBar))
}

///|
fn install_controls(lang : @ui.Locale) -> Array[View] {
  let t = key => lang.text(key)
  [
    reading(UpdateHint, placeholder=t(UpdateInfo)),
    button(DiskSample, t(DiskSample)),
    feedback(DiskResult),
    image_picker(lang),
    actions([
      button(Firmware(Install), t(Install), disabled=true),
      button(Accept, t(Accept), disabled=true),
    ]),
  ]
}
