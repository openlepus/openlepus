///|
fn update_card(lang : @ui.Locale, tf~ : Bool) -> View {
  let heading = lang.text(if tf { TfActions } else { Update })
  settings_panel([
    settings_heading(lang, System, heading, "upload", toggle=heading),
    reading(Release, placeholder=lang.text(VersionLoading)),
    feedback(RestartResult, inline=true),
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
          button(ShowRestart, lang.text(RestartAction), disabled=true),
          button(ShowReset, lang.text(Reset), disabled=true),
          feedback(Firmware(UpdateResult), inline=true),
        ]),
        confirmation(
          RestartForm,
          Message(lang.text(RestartInfo)),
          confirm=(DoRestart, lang.text(ConfirmRestart)),
          cancel=(CancelRestart, lang.text(Cancel)),
        ),
        confirmation(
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
fn image_picker(lang : @ui.Locale) -> View {
  file_picker(
    Firmware(Bundle),
    lang.text(Bundle),
    hint=lang.text(DropUpdate),
    filename=(Firmware(Filename), lang.text(ChooseFile)),
    info=Firmware(ImageInfo),
    progress=(Firmware(UploadProgress), lang.text(UploadBar)),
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
  [
    reading(UpdateHint, placeholder=lang.text(UpdateInfo)),
    button(DiskSample, lang.text(DiskSample)),
    feedback(DiskResult),
    image_picker(lang),
    actions([
      button(Firmware(Install), lang.text(Install), disabled=true),
      button(Accept, lang.text(Accept), disabled=true),
    ]),
  ]
}
