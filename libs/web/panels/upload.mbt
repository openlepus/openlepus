///|
pub let upload : @components.FilePicker[@ui.FirmwareElement] = {
  input: Bundle,
  filename: Filename,
  info: ImageInfo,
  progress: UploadProgress,
}

///|
pub let install : @components.ButtonProps[@ui.Element, @ui.Message] = {
  id: Firmware(Install),
  label: Install,
}

///|
pub let accept : @components.ButtonProps[@ui.Element, @ui.Message] = {
  id: Accept,
  label: Accept,
}

///|
pub let sample_disk : @components.ButtonProps[@ui.Element, @ui.Message] = {
  id: DiskSample,
  label: DiskSample,
}
