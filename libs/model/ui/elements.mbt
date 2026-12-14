///|
/// Only the HTML serializer and the Wasm DOM adapter need to spell IDs.
#derive(Eq, Debug)
pub(all) enum Element {
  Firmware(FirmwareElement)
  Toggle(Editor)
  Panel(Editor)
  Address(AddressField)
  Link(Port)
  Ip(Port)
  Flow(Port)
  Heading(String)
  Range(Int32)
  Tick(Int32)
  At(Int32)
  Accept
  Apply
  Area
  Available
  Bar
  Calculation
  CancelReset
  Chart
  Confirm
  Copy
  Cursor
  DoReset
  Empty
  Feedback
  Fill
  Help
  HelpTitle
  Hostname
  Language
  Latest
  Leases
  Line
  Maintenance
  Notice
  Page
  Percent
  Plot
  Release
  ResetForm
  ResetText
  Result
  SampleTime
  SampleValue
  ServiceHealth
  SetHttp
  ShowReset
  Span
  Status
  Theme
  ThemeIcon
  Total
  UpdateHint
  Updated
  Uptime
  Used
  WifiApply
  WifiClients
  WifiConfirm
  WifiEnabled
  WifiName
  WifiPassword
  WifiResult
  WifiSsid
  WifiState
}

///|
pub fn Element::id(self : Element) -> String {
  match self {
    Firmware(element) => element.id()
    Toggle(editor) => editor.name() + "-toggle"
    Panel(editor) => editor.name() + "-editor"
    Address(field) => "set-" + field.name()
    Link(port) => port.name() + "-link"
    Ip(port) => port.name() + "-ip"
    Flow(port) => port.name() + "-flow"
    Heading(name) => name + "-title"
    Range(seconds) => "range" + seconds.to_string()
    Tick(index) => "tick" + index.to_string()
    At(index) => "at" + index.to_string()
    Accept => "accept"
    Apply => "apply"
    Area => "area"
    Available => "available"
    Bar => "bar"
    Calculation => "calculation"
    CancelReset => "cancel-reset"
    Chart => "chart"
    Confirm => "confirm"
    Copy => "copy"
    Cursor => "cursor"
    DoReset => "do-reset"
    Empty => "empty"
    Feedback => "feedback"
    Fill => "fill"
    Help => "help"
    HelpTitle => "help-title"
    Hostname => "hostname"
    Language => "language"
    Latest => "latest"
    Leases => "leases"
    Line => "line"
    Maintenance => "maintenance"
    Notice => "notice"
    Page => "page"
    Percent => "percent"
    Plot => "plot"
    Release => "release"
    ResetForm => "reset-form"
    ResetText => "reset-text"
    Result => "result"
    SampleTime => "sample-time"
    SampleValue => "sample-value"
    ServiceHealth => "service-health"
    SetHttp => "set-http"
    ShowReset => "show-reset"
    Span => "span"
    Status => "status"
    Theme => "theme"
    ThemeIcon => "theme-icon"
    Total => "total"
    UpdateHint => "update-hint"
    Updated => "updated"
    Uptime => "uptime"
    Used => "used"
    WifiApply => "wifi-apply"
    WifiClients => "wifi-clients"
    WifiConfirm => "wifi-confirm"
    WifiEnabled => "wifi-enabled"
    WifiName => "wifi-name"
    WifiPassword => "wifi-password"
    WifiResult => "wifi-result"
    WifiSsid => "wifi-ssid"
    WifiState => "wifi-state"
  }
}

///|
/// Keep the recovery and image transfer bindings independent of the rest of
/// the dashboard. The pre-boot Wasm clients only link this small set of IDs.
#derive(Eq, Debug)
pub(all) enum FirmwareElement {
  Activity
  InstallTemplate
  MediaNote
  Approval
  Approve
  Bundle
  Check
  Filename
  ImageInfo
  Install
  Provision
  Repair
  UpdateResult
  UploadProgress
}

///|
pub fn FirmwareElement::id(self : FirmwareElement) -> String {
  match self {
    Activity => "activity"
    InstallTemplate => "install-template"
    MediaNote => "media-note"
    Approval => "approval"
    Approve => "approve"
    Bundle => "bundle"
    Check => "check"
    Filename => "filename"
    ImageInfo => "image-info"
    Install => "install"
    Provision => "provision"
    Repair => "repair"
    UpdateResult => "update-result"
    UploadProgress => "upload-progress"
  }
}
