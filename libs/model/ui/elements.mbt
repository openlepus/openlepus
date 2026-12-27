///|
#derive(Eq, Debug)
pub(all) enum ProbeAction {
  Echo
  A
  AAAA
}

///|
pub let probe_actions : Array[ProbeAction] = [Echo, A, AAAA]

///|
/// Only the HTML serializer and the Wasm DOM adapter need to spell IDs.
#derive(Eq, Debug)
pub(all) enum Element {
  Activity
  ActivityStatus
  ActivityRows
  ActivityAll
  ActivityNetwork
  ActivitySystem
  ActivityMore
  ActivityRow
  Operation(Editor)
  Firmware(FirmwareElement)
  Toggle(Editor)
  ToggleLabel(Editor)
  EditorTitle(Editor)
  Panel(Editor)
  Address(AddressField)
  Link(Port)
  GatewayTarget
  WanSource
  WanResolver
  GatewayWhen
  Internet
  Ip(Port)
  Flow(Port)
  Rate(Direction)
  RateUnit(Direction)
  Trace(Direction)
  Shade(Direction)
  Wash(Direction)
  TrafficPlot
  TrafficScale
  TrafficEmpty
  TrafficPause
  TrafficWhen
  TrafficCursor
  TrafficSpan
  Resources
  Diagnostics
  TablePrevious
  TableNext
  TableButton(@model.NetworkTable)
  TableStatus
  TableRows
  DiagnosticAlert
  DiagnosticResult(Diagnostic)
  DiagnosticAge(Diagnostic)
  ProcSource
  ProcRead
  ProcTail
  ProcStatus
  ProcOutput
  DiagnosticAdvice
  ProbeTarget
  ProbeResolver
  Probe(ProbeAction)
  ProbeStatus
  ProbeOutput
  ListenerRefresh
  ListenerStatus
  ListenerRows
  SpaceRefresh
  SpaceRows
  ProcessRefresh
  ProcessStatus
  ProcessRows
  OpenSystem
  ShowRestart
  RestartForm
  CancelRestart
  DoRestart
  RestartResult
  ServiceRestartRefresh
  ServiceRestartManager
  ServiceRestartNetwork
  ServiceRestartHttps
  ServiceRestartNtp
  ServiceRestartDns
  ServiceRestartDhcp
  ServiceRestartReview
  ServiceRestartLabel
  ServiceRestartConfirm
  ServiceRestartCancel
  ServiceRestartFeedback
  Dns
  DnsPanel(@model.NetworkKind)
  DnsLocal(@model.NetworkKind)
  DnsUpstream(@model.NetworkKind)
  DnsPeriod(@model.NetworkKind)
  DnsCount(@model.NetworkKind, DnsMetric)
  LeaseRow
  LeaseCount
  LeaseWhen
  LeaseEmpty
  LeaseToggle
  Pool
  DhcpStatus
  LeaseStorage
  DhcpPool
  PoolConflict
  PoolEmpty
  Reservations
  ReservationHint
  ReservationList
  ReservationRow
  ReservationMac(Int32)
  ReservationIp(Int32)
  RemoveReservation(Int32)
  AddReservation
  Review(Editor)
  Remaining(Editor)
  Live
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
  Controller
  Storage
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
  Setup
  SetupAddress
  SetupEdit
  SetupGuide
  SetupReconnect
  SetupRoute
  SetupNext
  SetupFallback
  SetHttp
  SetDhcp
  ShowReset
  Span
  Status
  Theme
  ThemeIcon
  Total
  DiskSample
  DiskResult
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
  WifiWhen
}

///|
pub fn Element::id(self : Element) -> String {
  match self {
    // Generated bindings
    Activity => "device-activity"
    ActivityStatus => "activity-status"
    ActivityRows => "activity-rows"
    ActivityAll => "activity-all"
    ActivityNetwork => "activity-network"
    ActivitySystem => "activity-system"
    ActivityMore => "activity-more"
    ActivityRow => "activity-row"
    Link(Wan) => "wan-link"
    Link(Lan) => "lan-link"
    GatewayTarget => "gateway-target"
    WanSource => "wan-source"
    WanResolver => "wan-resolver"
    GatewayWhen => "gateway-when"
    Internet => "internet"
    Ip(Wan) => "wan-ip"
    Ip(Lan) => "lan-ip"
    Flow(Wan) => "wan-flow"
    Flow(Lan) => "lan-flow"
    TrafficPlot => "traffic-plot"
    TrafficScale => "traffic-scale"
    TrafficEmpty => "traffic-empty"
    TrafficPause => "traffic-pause"
    TrafficWhen => "traffic-when"
    TrafficCursor => "traffic-cursor"
    TrafficSpan => "traffic-span"
    Resources => "resources"
    Diagnostics => "diagnostics"
    TablePrevious => "table-previous"
    TableNext => "table-next"
    TableStatus => "table-status"
    TableRows => "table-rows"
    DiagnosticAlert => "diagnostic-alert"
    ProcSource => "proc-source"
    ProcRead => "proc-read"
    ProcTail => "proc-tail"
    ProcStatus => "proc-status"
    ProcOutput => "proc-output"
    DiagnosticAdvice => "diagnostic-advice"
    ProbeTarget => "probe-target"
    ProbeResolver => "probe-resolver"
    Probe(Echo) => "probe-echo"
    Probe(A) => "probe-a"
    Probe(AAAA) => "probe-aaaa"
    ProbeStatus => "probe-status"
    ProbeOutput => "probe-output"
    ListenerRefresh => "listener-refresh"
    ListenerStatus => "listener-status"
    ListenerRows => "listener-rows"
    SpaceRefresh => "space-refresh"
    SpaceRows => "space-rows"
    ProcessRefresh => "process-refresh"
    ProcessStatus => "process-status"
    ProcessRows => "process-rows"
    OpenSystem => "open-system"
    ShowRestart => "show-restart"
    RestartForm => "restart-form"
    CancelRestart => "cancel-restart"
    DoRestart => "do-restart"
    RestartResult => "restart-result"
    ServiceRestartRefresh => "service-restart-refresh"
    ServiceRestartManager => "service-restart-manager"
    ServiceRestartNetwork => "service-restart-network"
    ServiceRestartHttps => "service-restart-https"
    ServiceRestartNtp => "service-restart-ntp"
    ServiceRestartDns => "service-restart-dns"
    ServiceRestartDhcp => "service-restart-dhcp"
    ServiceRestartReview => "service-restart-review"
    ServiceRestartLabel => "service-restart-label"
    ServiceRestartConfirm => "service-restart-confirm"
    ServiceRestartCancel => "service-restart-cancel"
    ServiceRestartFeedback => "service-restart-feedback"
    Dns => "dns"
    LeaseRow => "lease-row"
    LeaseCount => "lease-count"
    LeaseWhen => "lease-when"
    LeaseEmpty => "lease-empty"
    LeaseToggle => "lease-toggle"
    Pool => "pool"
    DhcpStatus => "dhcp-status"
    LeaseStorage => "lease-storage"
    DhcpPool => "dhcp-pool"
    PoolConflict => "pool-conflict"
    PoolEmpty => "pool-empty"
    Reservations => "reservations"
    ReservationHint => "reservation-hint"
    ReservationList => "reservation-list"
    ReservationRow => "reservation-row"
    ReservationMac(i) => "reservation-mac-\{i}"
    ReservationIp(i) => "reservation-ip-\{i}"
    RemoveReservation(i) => "remove-reservation-\{i}"
    AddReservation => "add-reservation"
    Live => "live"
    Accept => "accept"
    Apply => "apply"
    Area => "area"
    Available => "available"
    Bar => "bar"
    Calculation => "calculation"
    CancelReset => "cancel-reset"
    Chart => "chart"
    Confirm => "confirm"
    Controller => "controller"
    Storage => "storage"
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
    Setup => "setup"
    SetupAddress => "setup-address"
    SetupEdit => "setup-edit"
    SetupGuide => "setup-guide"
    SetupReconnect => "setup-reconnect"
    SetupRoute => "setup-route"
    SetupNext => "setup-next"
    SetupFallback => "setup-fallback"
    SetHttp => "set-http"
    SetDhcp => "set-dhcp"
    ShowReset => "show-reset"
    Span => "span"
    Status => "status"
    Theme => "theme"
    ThemeIcon => "theme-icon"
    Total => "total"
    DiskSample => "disk-sample"
    DiskResult => "disk-result"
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
    WifiWhen => "wifi-when"
    // End bindings
    Operation(editor) => editor.name() + "-steps"
    Firmware(element) => element.id()
    Toggle(editor) => editor.name() + "-toggle"
    ToggleLabel(editor) => editor.name() + "-toggle-label"
    EditorTitle(editor) => editor.name() + "-title"
    Panel(editor) => editor.name() + "-editor"
    Address(field) => "set-" + field.name()
    Rate(direction) => direction.name() + "-rate"
    RateUnit(direction) => direction.name() + "-unit"
    Trace(direction) => direction.name() + "-line"
    Shade(direction) => direction.name() + "-area"
    Wash(direction) => direction.name() + "-fill"
    TableButton(table) =>
      match table {
        Links => "table-links"
        Addresses => "table-addresses"
        Routes => "table-routes"
        Neighbors => "table-neighbors"
      }
    DiagnosticResult(check) => "check-" + check.label().code()
    DiagnosticAge(check) => "age-" + check.label().code()
    DnsPanel(Wired) => "dns-wired"
    DnsPanel(Wireless) => "dns-wireless"
    DnsLocal(kind) => Element::DnsPanel(kind).id() + "-local"
    DnsUpstream(kind) => Element::DnsPanel(kind).id() + "-upstream"
    DnsPeriod(kind) => Element::DnsPanel(kind).id() + "-period"
    DnsCount(kind, metric) => Element::DnsPanel(kind).id() + "-" + metric.name()
    Review(editor) => editor.name() + "-review"
    Remaining(editor) => editor.name() + "-remaining"
    Heading(name) => name + "-title"
    Range(seconds) => "range" + seconds.to_string()
    Tick(index) => "tick" + index.to_string()
    At(index) => "at" + index.to_string()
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
  WriteProgress
}

///|
pub fn FirmwareElement::id(self : FirmwareElement) -> String {
  match self {
    // Generated bindings
    Activity => "activity"
    InstallTemplate => "install-template"
    MediaNote => "media-note"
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
    WriteProgress => "write-progress"
    // End bindings
  }
}
