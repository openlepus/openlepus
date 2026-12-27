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
          button({ id: ShowRestart, label: t(RestartAction), }, disabled=true),
          button({ id: ShowReset, label: t(Reset), }, disabled=true),
          feedback(Firmware(UpdateResult)),
        ]),
        confirmation({
          id: RestartForm,
          prompt: Message(t(RestartInfo)),
          confirm: { id: DoRestart, label: t(ConfirmRestart), },
          cancel: { id: CancelRestart, label: t(Cancel), },
        }),
        confirmation({
          id: ResetForm,
          prompt: TextEntry(ResetText, t(ResetInfo)),
          confirm: { id: DoReset, label: t(Erase), },
          cancel: { id: CancelReset, label: t(Cancel), },
        }),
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
    button({ id: DiskSample, label: t(DiskSample), }),
    feedback(DiskResult),
    image_picker(lang),
    actions([
      button({ id: Firmware(Install), label: t(Install), }, disabled=true),
      button({ id: Accept, label: t(Accept), }, disabled=true),
    ]),
  ]
}
