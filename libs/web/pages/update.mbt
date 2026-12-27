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
          @panels.show_restart.view(t, disabled=true),
          @panels.show_reset.view(t, disabled=true),
          feedback(Firmware(UpdateResult)),
        ]),
        @panels.restart.view(t),
        @panels.reset.view(t),
        operation_steps(System),
      ],
    ),
  ])
}

///|
fn image_picker(lang : @ui.Locale) -> View {
  @panels.upload
  .map(id => @ui.Element::Firmware(id))
  .view(
    key => lang.text(key),
    {
      label: Bundle,
      hint: DropUpdate,
      filename: ChooseFile,
      progress: UploadBar,
    },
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
    @panels.sample_disk.view(t),
    feedback(DiskResult),
    image_picker(lang),
    actions([
      @panels.install.view(t, disabled=true),
      @panels.accept.view(t, disabled=true),
    ]),
  ]
}
