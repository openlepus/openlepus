///|
#derive(Eq, Debug)
pub(all) enum Locale {
  ZhCN
  En
}

///|
pub fn Locale::tag(self : Locale) -> String {
  match self {
    ZhCN => "zh-CN"
    En => "en"
  }
}

///|
/// An explicit browser preference takes priority over the first highest-weight match.
pub fn negotiate(header : String, cookie~ : String = "") -> Locale {
  for item in cookie.split(";") {
    match item.trim() {
      "openlepus_lang=en" => return En
      "openlepus_lang=zh-CN" => return ZhCN
      _ => ()
    }
  }
  let mut best = ZhCN
  let mut weight = 0.0
  for item in header.to_lower().split(",") {
    let parts = item.split(";").to_array()
    let q = match parts {
      [_] => 1.0
      [_, param] => {
        guard param.trim().strip_prefix("q=") is Some(value) else { continue }
        @string.parse_double(value) catch {
          _ => continue
        }
      }
      _ => continue
    }
    guard q > weight && q <= 1.0 else { continue }
    let tag = parts[0].trim()
    if tag == "en" || tag.has_prefix("en-") {
      best = En
    } else if tag == "zh" ||
      tag == "zh-cn" ||
      tag == "zh-hans" ||
      tag.has_prefix("zh-hans-") ||
      tag == "*" {
      best = ZhCN
    } else {
      continue
    }
    weight = q
  }
  best
}

///|
/// Both the message and all its arguments are checked at the call site.
#derive(Eq, Debug)
pub(all) enum Message {
  SendingAction
  DeviceActivity
  ActivityTitle
  ActivityTime
  ActivityUnavailable
  ActivityEmpty
  ActivityOld
  ActivityReset
  ActivityGap
  ActivityFilter
  ActivityAll
  ActivityNetwork
  ActivitySystem
  ActivityMore
  ActivitySubject(@model.EventSubject)
  ActivityStep(@model.EventKind)
  ActivityLevel(@model.Severity)
  Problem(@model.SettingsProblem)
  Notice(@model.WirelessNotice)
  Service(@model.NetworkService)
  ServiceDrifted(name~ : String)
  ServiceUnknown(name~ : String)
  DnsTimeout(@model.NetworkKind)
  DnsTitle(@model.NetworkKind)
  DnsLocal(@model.Condition)
  DnsUnavailable
  DnsLocalOnly
  DnsNoResolver
  DnsUpstream(@model.UpstreamResult?)
  DnsPeriod
  DnsNoCounts
  DnsNotReported
  DnsCount(DnsMetric)
  ServiceStale(name~ : String)
  TablePrevious
  TableNext
  TableButton(@model.NetworkTable)
  TableColumns(@model.NetworkTable)
  TableLoading
  TableUnavailable
  TableEmpty
  TableSnapshot
  Diagnostics
  ProbeTitle
  ProbeTarget
  ProbeResolver
  Probe(ProbeAction)
  ProbeLoading
  ProbeUnavailable
  ProbeInvalid
  ProbeNoReply
  ProbeReply(String)
  ProbeDnsCode(String)
  ProbeTimeout
  ProbeEmpty
  ProbeSnapshot
  ListenerRefresh
  ListenerLoading
  ListenerUnavailable
  ListenerSnapshot
  ListenerIPv4Only
  ListenerEmpty
  ListenerColumns
  SpaceRefresh
  SpaceLoading
  SpaceUnavailable
  SpaceMissing
  SpaceBytes(total~ : String, free~ : String, available~ : String)
  ProcessRefresh
  ProcessLoading
  ProcessUnavailable
  ProcessSnapshot
  ProcessColumns
  ProcessEmpty
  KernelTitle
  KernelWindow
  KernelLevels
  KernelEmergency
  KernelAlert
  KernelCritical
  KernelError
  KernelWarning
  KernelNotice
  KernelInfo
  KernelDebug
  KernelUnknown
  KernelEvents
  KernelLinkUp
  KernelLinkDown
  KernelOom
  KernelIo
  ProcTitle
  ProcRead
  ProcTail
  ProcSnapshot
  ProcMissing
  ProcDenied
  ProcOversized
  ProcUnavailable
  ProcLimited
  ProcEmpty
  ProcLabel(@model.ProcSource)
  WanAlert
  DnsAlert
  ServiceAlert
  StorageAlert
  LocalDns
  UpstreamDns
  SettingsStore(@model.NetworkKind)
  NoSaveError
  CheckResult(@model.Condition)
  CheckConnection
  CheckResolver
  CheckService
  CheckStorage
  RescueGuide
  TfActions
  SystemActions
  RestartAction
  RestartInfo
  ConfirmRestart
  RestartInvalid
  RestartSubmitting
  RestartWaiting
  RestartUnconfirmed
  RestartObserved
  NewBoot
  RestartUnknown
  Theme
  Help
  Device
  Hostname
  Copy
  Uptime
  Usage
  Total
  Used
  Available
  Memory
  MemoryHelp
  MemoryInfo
  Period
  Minutes(minutes~ : String)
  Close
  HostInfo
  Interruptions
  RecoveryInfo
  Trend
  TrendInfo
  PageTitle
  Overview
  NetworkOverview
  LiveSession
  NetworkInfo
  Live
  Resources
  HardwareInfo
  KernelVersion
  RateTitle
  RateInfo
  RateLabel(Direction)
  InspectRate
  PauseTraffic
  ResumeTraffic
  NoRate
  RateSpan(seconds~ : String)
  Current
  Paused
  TimeLeft(time~ : String)
  ShowAll
  LastKnown
  Pool(first~ : String, last~ : String)
  LeaseStorage(@model.LeaseStorage)
  LeaseStorageUnknown
  PoolUsage(@model.PoolOccupancy)
  PoolUnknown
  PoolEmpty
  AddressConflicts
  Reservations
  ReservationHelp
  SavedReservations
  ReservationMac
  ReservationIp
  AddReservation
  RemoveReservation
  ReservationField(label~ : String, index~ : Int32)
  Review(Editor)
  DeadlineShort(seconds~ : String)
  Loading
  DashboardUpdated
  Admin
  Guest
  Host
  UsedMemory
  Inspect
  Waiting
  WaitingMemory
  Wan
  Lan
  Checking
  Local
  Leases
  Reading
  Settings
  WanIp
  WanDhcp
  WanSource(@model.UplinkState)
  WanPrefix
  Gateway
  Resolver
  LanIp
  LanPrefix
  PoolStart
  PoolEnd
  Wired
  WiredSettings
  WiredInfo
  Setup
  SetupEdit
  SetupGuide
  SetupReview
  SetupReconnect
  SetupRelay
  SetupFallback
  AllowHttp
  Apply
  Confirm
  Wireless
  WifiSettings
  NoClients
  Ssid
  Password
  EnableWifi
  WifiInfo
  WifiApply
  Update
  DiskSample
  DiskSampling
  DiskUnavailable
  DiskDenied
  DiskUnsupportedProfile
  DiskUnverified
  VersionLoading
  BuildUnavailable
  TfBuild(label~ : String)
  UpdateInfo
  ChooseFile
  DropUpdate
  Bundle
  Install
  Accept
  Reset
  ResetInfo
  Erase
  Cancel
  Choose
  Uploading
  UploadBar
  WriteBar
  Recovery
  Trial
  Confirmed
  UpdateDeadline(seconds~ : String)
  RecoveryHint
  Deadline
  TrialUnverified
  TrialEnded
  Saved
  Restored
  Collapse
  OneDay(days~ : String, clock~ : String)
  Days(days~ : String, clock~ : String)
  Updated(time~ : String)
  Stale
  Retry
  GatewayReply
  NoGatewayReply
  GatewayUnknown
  GatewayPing
  InternetUnverified
  JustNow
  AgeUnknown
  EvidenceStale(seconds~ : String)
  Traffic(rx~ : String, tx~ : String)
  Unknown
  NoLeases
  LeaseInfo
  LeasesUnavailable
  LeaseExpired
  LeaseUnlimited
  LeaseUnknown
  Copied
  CopyFailed
  WifiUnknown
  Inventory
  RadioSource
  RadioAbsent
  RadioReady
  RadioUnready
  Disabled
  Associated
  StationsUnknown
  RecordSeconds(seconds~ : String)
  RecordMinutes(minutes~ : String, seconds~ : String)
  Next
  Sample(time~ : String, value~ : String)
  LostUpdate
  Lost
  SwitchLanguage
  Language
  WifiUnavailable
  TrialExpired
  Saving
  TrialPending
  WifiFormat
  WifiApplying
  WiredApplying
  LocalOnly
  Busy
  CheckTrial
  ResetToken
  Resetting
  UpdateExpired
  UpdateConfirmed
  WifiPending
  UpdateInvalid
  Restarting
  UpdateFailed
  UpdatePending
  ServiceRestartDone
  ServiceRestartUnknown
  ServiceRestartUnavailable
  ServiceRestartRefresh
  ServiceRestartManager
  ServiceRestartReviewManager
  ServiceRestartNetwork
  ServiceRestartReviewNetwork
  ServiceRestartReviewHttps
  ServiceRestartReviewNtp
  ServiceRestartHttps
  ServiceRestartNtp
  ServiceRestartDns
  ServiceRestartDhcp
  ServiceRestartReviewDns
  ServiceRestartReviewDhcp
  ServiceRestartLoading
  ServiceRestartSubmitting
  SettingsOrigin
  SettingsLarge
  SettingsBusy
  ControllerUnavailable
  StorageUnavailable
  Storage(@model.NetworkKind, @model.StorageState)
  ControllerStale
  ControllerUnknown
  Reconnect
  SettingsFormat
  LeaseConflict
  Switching(address~ : String, seconds~ : String)
  NotFound
  Method
  Unavailable
  SettingsFailed
}

///|
fn Message::entry(self : Message) -> (String, (String, String)) {
  match self {
    ActivitySubject(Service(service)) => Message::Service(service).entry()
    SendingAction =>
      ("sending_action", ("正在提交请求…", "Sending request…"))
    DeviceActivity => ("device_activity", ("设备操作", "Device activity"))
    ActivityTitle => ("activity_title", ("操作记录", "Activity"))
    ActivityTime =>
      (
        "activity_time",
        ("时间从设备启动时算起", "Times show uptime since boot"),
      )
    ActivityUnavailable =>
      (
        "activity_unavailable",
        ("暂时无法读取记录", "Activity unavailable"),
      )
    ActivityEmpty =>
      ("activity_empty", ("还没有相关记录", "No matching events yet"))
    ActivityOld =>
      (
        "activity_old",
        ("部分记录暂未更新", "Some events may be out of date"),
      )
    ActivityReset =>
      (
        "activity_reset",
        ("记录已从新会话开始", "New activity session"),
      )
    ActivityGap =>
      (
        "activity_gap",
        (
          "部分记录已移出或缺失", "Some events have expired or are missing",
        ),
      )
    ActivityFilter =>
      ("activity_filter", ("筛选操作记录", "Filter activity"))
    ActivityAll => ("activity_all", ("全部", "All"))
    ActivityNetwork => ("activity_network", ("网络", "Network"))
    ActivitySystem => ("activity_system", ("系统", "System"))
    ActivityMore => ("activity_more", ("查看新记录", "Show new events"))
    ActivitySubject(Wired) =>
      ("activity_wired", ("有线设置", "Wired settings"))
    ActivitySubject(Wireless) =>
      ("activity_wifi", ("无线设置", "Wi-Fi settings"))
    ActivitySubject(Update) =>
      ("activity_update", ("系统升级", "System update"))
    ActivitySubject(SystemConfirm) =>
      ("activity_confirm", ("确认系统版本", "Version confirmation"))
    ActivitySubject(Restart) =>
      ("activity_restart", ("重启设备", "Device restart"))
    ActivitySubject(Reset) =>
      ("activity_reset_device", ("恢复出厂设置", "Factory reset"))
    ActivityStep(Checking) =>
      ("event_checking", ("正在检查请求", "Checking request"))
    ActivityStep(Accepted) =>
      ("event_queued", ("设备已接受请求", "Request accepted"))
    ActivityStep(Rejected) =>
      ("event_rejected", ("请求被拒绝", "Request rejected"))
    ActivityStep(Applying) =>
      ("event_applying", ("正在应用更改", "Applying changes"))
    ActivityStep(TrialActive) =>
      (
        "event_trial",
        (
          "试用已生效，等待确认", "Trial active, awaiting confirmation",
        ),
      )
    ActivityStep(Saving) => ("event_saving", ("正在保存", "Saving"))
    ActivityStep(SaveFailed) =>
      ("event_save_failed", ("保存失败", "Save failed"))
    ActivityStep(DurabilityUnknown) =>
      (
        "event_sync",
        ("尚未核实是否已写入存储", "Storage write unverified"),
      )
    ActivityStep(BootRecordSaved) =>
      (
        "event_boot_saved",
        ("启动记录已写入并核实", "Boot record saved and verified"),
      )
    ActivityStep(Confirmed) =>
      ("event_confirmed", ("已确认并保存", "Confirmed and saved"))
    ActivityStep(RollingBack) =>
      ("event_rollback", ("正在回退", "Rolling back"))
    ActivityStep(RolledBack) =>
      (
        "event_restored",
        ("已恢复之前的设置", "Previous settings restored"),
      )
    ActivityStep(Missing) =>
      (
        "event_missing",
        ("未按预期运行", "Service not running as expected"),
      )
    ActivityStep(Repairing) =>
      ("event_repair", ("正在尝试修复", "Attempting repair"))
    ActivityStep(Recovered) =>
      ("event_recovered", ("已核实恢复", "Recovery verified"))
    ActivityStep(Unknown) =>
      ("event_unknown", ("尚未核实结果", "Outcome unverified"))
    ActivityStep(Receiving) =>
      ("event_receiving", ("正在接收升级包", "Receiving update"))
    ActivityStep(Verifying) =>
      ("event_verifying", ("正在校验升级包", "Verifying update"))
    ActivityStep(Writing) =>
      ("event_writing", ("正在写入系统镜像", "Writing system image"))
    ActivityStep(Failed) =>
      ("event_failed", ("操作失败", "Operation failed"))
    ActivityStep(Completed) => ("event_complete", ("已完成", "Completed"))
    ActivityStep(Restarting) =>
      ("event_restart", ("已请求重启", "Restart requested"))
    ActivityLevel(Info) => ("level_info", ("信息", "Info"))
    ActivityLevel(Warning) => ("level_warning", ("注意", "Warning"))
    ActivityLevel(Error) => ("level_error", ("错误", "Error"))
    TablePrevious => ("table_previous", ("上一页", "Previous page"))
    TableNext => ("table_next", ("下一页", "Next page"))
    TableButton(table) =>
      match table {
        Links => ("table_links", ("网络接口", "Interfaces"))
        Addresses => ("table_addresses", ("IP 地址", "IP addresses"))
        Routes => ("table_routes", ("路由表", "Routes"))
        Neighbors => ("table_neighbors", ("邻居表", "Neighbors"))
      }
    TableColumns(table) =>
      match table {
        Links =>
          (
            "columns_links",
            (
              "索引\t接口\tMTU\t标志\t硬件地址", "Index\tName\tMTU\tFlags\tHardware address",
            ),
          )
        Addresses =>
          (
            "columns_addresses",
            (
              "索引\t地址族\t地址/前缀\t作用域", "Index\tFamily\tAddress/prefix\tScope",
            ),
          )
        Routes =>
          (
            "columns_routes",
            (
              "表\t地址族\t目标/前缀\t网关\t接口索引\t类型", "Table\tFamily\tDestination/prefix\tGateway\tInterface index\tType",
            ),
          )
        Neighbors =>
          (
            "columns_neighbors",
            (
              "索引\t地址族\t地址\t硬件地址\t状态", "Index\tFamily\tAddress\tHardware address\tState",
            ),
          )
      }
    TableLoading => ("table_loading", ("正在读取…", "Reading…"))
    TableUnavailable =>
      ("table_unavailable", ("暂时无法读取", "Reading unavailable"))
    TableEmpty => ("table_empty", ("没有条目", "No entries"))
    TableSnapshot =>
      (
        "table_snapshot",
        (
          "内核快照，点击可刷新", "Kernel snapshot. Select again to refresh.",
        ),
      )
    Diagnostics => ("diagnostics", ("网络诊断", "Network diagnostics"))
    ListenerRefresh =>
      ("listener_refresh", ("查看监听端口", "View listening ports"))
    ListenerLoading =>
      (
        "listener_loading",
        ("正在读取监听端口…", "Reading listening ports…"),
      )
    ListenerUnavailable =>
      (
        "listener_unavailable",
        ("监听端口信息暂不可用", "Listening ports unavailable"),
      )
    ListenerSnapshot =>
      (
        "listener_snapshot",
        (
          "TCP 监听端口和未连接的 UDP 端口", "TCP listeners and unconnected UDP ports",
        ),
      )
    ListenerIPv4Only =>
      (
        "listener_ipv4only",
        (
          "仅显示 IPv4，系统未提供 IPv6 端口表", "IPv4 only. IPv6 socket tables are unavailable.",
        ),
      )
    ListenerEmpty =>
      ("listener_empty", ("没有监听端口", "No listening ports"))
    ListenerColumns =>
      ("listener_columns", ("协议\t本地端点", "Proto\tLocal endpoint"))
    SpaceRefresh =>
      ("space_refresh", ("查看文件系统容量", "View filesystem space"))
    SpaceLoading =>
      (
        "space_loading",
        ("正在读取容量…", "Reading filesystem space…"),
      )
    SpaceUnavailable =>
      (
        "space_unavailable",
        ("容量信息暂不可用", "Filesystem information unavailable"),
      )
    SpaceMissing =>
      (
        "space_missing",
        ("未挂载或暂不可用", "Not mounted or unavailable"),
      )
    SpaceBytes(total~, free~, available~) =>
      (
        "space_bytes",
        (
          "总计 \{total} B · 空闲 \{free} B · 普通用户可用 \{available} B",
          "Total \{total} B · Free \{free} B · Available to users \{available} B",
        ),
      )
    ProbeTitle => ("probe_title", ("网络探测", "Network probes"))
    ProbeTarget =>
      ("probe_target", ("IPv4 地址或域名", "IPv4 address or DNS name"))
    ProbeResolver =>
      (
        "probe_resolver",
        (
          "DNS 服务器 IPv4（留空使用本机）", "DNS server IPv4 (blank uses this device)",
        ),
      )
    Probe(Echo) => ("probe_echo", ("探测 IPv4", "Probe IPv4"))
    Probe(A) => ("probe_a", ("查询 A", "Query A"))
    Probe(AAAA) => ("probe_aaaa", ("查询 AAAA", "Query AAAA"))
    ProbeLoading => ("probe_loading", ("正在探测…", "Running probe…"))
    ProbeUnavailable =>
      (
        "probe_unavailable",
        ("探测执行失败或暂不可用", "Probe failed or unavailable"),
      )
    ProbeInvalid =>
      (
        "probe_invalid",
        (
          "请检查地址、域名及 DNS 服务器", "Check the address, DNS name and server",
        ),
      )
    ProbeNoReply =>
      (
        "probe_no_reply",
        ("两秒内没有收到回复", "No reply within two seconds"),
      )
    ProbeReply(ms) =>
      (
        "probe_reply",
        ("收到回复，用时 \{ms} 毫秒", "Reply in \{ms} ms"),
      )
    ProbeDnsCode(code) =>
      ("probe_dns_code", ("DNS 响应码 \{code}", "DNS response code \{code}"))
    ProbeTimeout =>
      ("probe_timeout", ("DNS 查询超时", "DNS query timed out"))
    ProbeEmpty =>
      ("probe_empty", ("没有对应的 DNS 记录", "No matching DNS records"))
    ProbeSnapshot =>
      (
        "probe_snapshot",
        (
          "本次探测结果，不会自动重试", "Probe result. No automatic retry",
        ),
      )
    ProcessRefresh => ("process_refresh", ("查看进程", "View processes"))
    ProcessLoading =>
      ("process_loading", ("正在读取进程…", "Reading processes…"))
    ProcessUnavailable =>
      (
        "process_unavailable",
        ("进程信息暂不可用", "Process information unavailable"),
      )
    ProcessSnapshot =>
      (
        "process_snapshot",
        (
          "进程快照，点击可刷新", "Process snapshot. Select again to refresh",
        ),
      )
    ProcessColumns =>
      (
        "process_columns",
        (
          "PID\t父 PID\t驻留内存 KiB\t状态\t名称\t角色", "PID\tParent PID\tRSS KiB\tState\tName\tRole",
        ),
      )
    ProcessEmpty =>
      ("process_empty", ("没有可读取的进程", "No readable processes"))
    KernelTitle =>
      ("kernel_title", ("内核日志摘要", "Kernel log summary"))
    KernelWindow =>
      (
        "kernel_window",
        (
          "最近最多 256 KiB，仅显示计数", "Latest 256 KiB at most, counts only",
        ),
      )
    KernelLevels =>
      ("kernel_levels", ("日志级别（行数）", "Lines by severity"))
    KernelEmergency => ("kernel_emergency", ("紧急", "Emergency"))
    KernelAlert => ("kernel_alert", ("警报", "Alert"))
    KernelCritical => ("kernel_critical", ("严重", "Critical"))
    KernelError => ("kernel_error", ("错误", "Error"))
    KernelWarning => ("kernel_warning", ("警告", "Warning"))
    KernelNotice => ("kernel_notice", ("通知", "Notice"))
    KernelInfo => ("kernel_info", ("信息", "Info"))
    KernelDebug => ("kernel_debug", ("调试", "Debug"))
    KernelUnknown => ("kernel_unknown", ("未分类", "Unclassified"))
    KernelEvents =>
      (
        "kernel_events",
        ("事件关键词匹配行数", "Lines matching event patterns"),
      )
    KernelLinkUp => ("kernel_linkup", ("链路接通", "Link up"))
    KernelLinkDown => ("kernel_linkdown", ("链路断开", "Link down"))
    KernelOom =>
      ("kernel_oom", ("内存不足终止进程", "Out-of-memory kills"))
    KernelIo => ("kernel_io", ("设备读写错误", "Device I/O errors"))
    ProcTitle => ("proc_title", ("内核诊断", "Kernel diagnostics"))
    ProcRead => ("proc_read", ("读取", "Read"))
    ProcTail => ("proc_tail", ("仅显示最后 20 行", "Show last 20 lines"))
    ProcSnapshot =>
      ("proc_snapshot", ("读取时的快照", "Snapshot at read time"))
    ProcMissing => ("proc_missing", ("未找到该来源", "Source not found"))
    ProcDenied => ("proc_denied", ("设备拒绝读取", "Read access denied"))
    ProcOversized =>
      (
        "proc_oversized",
        (
          "文件超过 64 KiB，未显示内容", "File exceeds 64 KiB. No content shown.",
        ),
      )
    ProcUnavailable =>
      ("proc_unavailable", ("暂时无法读取", "Reading unavailable"))
    ProcLimited =>
      ("proc_limited", ("仅列出 256 项", "Listing limited to 256 entries"))
    ProcEmpty => ("proc_empty", ("内容为空", "No entries"))
    ProcLabel(Directory) => ("proc_directory", ("目录", "Directory"))
    ProcLabel(Uptime) => ("proc_uptime", ("运行时间", "Uptime"))
    ProcLabel(Memory) => ("proc_memory", ("内存", "Memory"))
    ProcLabel(Statistics) =>
      ("proc_statistics", ("系统统计", "System statistics"))
    ProcLabel(Filesystems) =>
      ("proc_filesystems", ("文件系统", "Filesystems"))
    ProcLabel(Interfaces) =>
      ("proc_interfaces", ("网络接口", "Network interfaces"))
    ProcLabel(Routes) => ("proc_routes", ("路由表", "Routes"))
    WanAlert => ("wan_alert", ("请检查 WAN", "Check WAN"))
    DnsAlert => ("dns_alert", ("请检查 DNS", "Check DNS"))
    ServiceAlert => ("service_alert", ("服务未就绪", "Check services"))
    StorageAlert => ("storage_alert", ("请检查存储", "Check storage"))
    LocalDns => ("local_dns", ("本地 DNS", "Local DNS"))
    UpstreamDns => ("upstream_dns", ("上游 DNS", "Upstream DNS"))
    SettingsStore(Wired) =>
      ("wired_store", ("有线设置存储", "Wired settings storage"))
    SettingsStore(Wireless) =>
      ("wifi_store", ("无线设置存储", "Wi-Fi settings storage"))
    NoSaveError =>
      ("no_save_error", ("未报告保存错误", "No save error reported"))
    CheckResult(Ready) => ("check_ready", ("就绪", "Ready"))
    CheckResult(Disabled) => ("check_disabled", ("已停用", "Disabled"))
    CheckResult(Drifted) => ("check_down", ("未就绪", "Not ready"))
    CheckResult(TimedOut) =>
      ("check_timeout", ("检查超时", "Check timed out"))
    CheckResult(Unknown) => ("check_unknown", ("状态未知", "Unknown"))
    CheckConnection =>
      (
        "check_connection",
        (
          "检查 WAN 接线和上游网关。网关回复只能说明下一跳可达。",
          "Check the WAN cable and upstream gateway. A reply only verifies the next hop.",
        ),
      )
    CheckResolver =>
      (
        "check_resolver",
        (
          "检查有线设置中的 DNS 服务器和 WAN 地址，再从客户端重试域名解析。",
          "Check the DNS server and WAN address in wired settings, then retry a lookup from a client.",
        ),
      )
    CheckService =>
      (
        "check_service",
        (
          "设备将重试未就绪的服务。请查看最新检查结果。", "The router retries unavailable services. Check the next reading.",
        ),
      )
    CheckStorage =>
      (
        "check_storage",
        (
          "请先处理未完成的保存操作。写入期间请保持通电。",
          "Resolve pending saves first. Keep the router powered on while it writes.",
        ),
      )
    RescueGuide =>
      (
        "rescue_guide",
        (
          "若 Linux 无法启动且固件已进入 Web Rescue，请将电脑直连独立恢复网口，在隔离网络上设为 10.0.2.20/24，打开 http://10.0.2.15/ 查看磁盘状态。",
          "If Linux cannot start and the firmware enters Web Rescue, connect a computer directly to the isolated recovery port. Set 10.0.2.20/24 and open http://10.0.2.15/ to check the disk.",
        ),
      )
    TfActions =>
      (
        "tf_actions",
        ("重启与恢复出厂设置", "Restart and factory reset"),
      )
    SystemActions =>
      (
        "system_actions",
        ("查看系统更新和重启选项", "Show update and restart options"),
      )
    RestartAction => ("restart_action", ("重启设备", "Restart device"))
    RestartInfo =>
      (
        "restart_info",
        (
          "重启会暂时中断网络和管理连接。已保存的设置和文件将保留。请保持此页打开，等待设备重新上线。",
          "Restarting briefly interrupts network and management access. Saved settings and files stay intact. Leave this page open to see when the device returns.",
        ),
      )
    ConfirmRestart => ("confirm_restart", ("确认重启", "Confirm restart"))
    RestartInvalid =>
      (
        "restart_invalid",
        (
          "请在当前管理页确认重启。", "Confirm the restart on the current dashboard.",
        ),
      )
    RestartSubmitting =>
      (
        "restart_submitting",
        ("正在请求设备重启…", "Requesting a restart…"),
      )
    RestartWaiting =>
      (
        "restart_waiting",
        (
          "设备正在重启，等待管理连接恢复。", "Restart requested. Waiting for the device to reconnect.",
        ),
      )
    RestartUnconfirmed =>
      (
        "restart_unconfirmed",
        (
          "未收到重启确认，正在等待设备重新上线。请勿重复提交。",
          "No acknowledgement yet. Waiting for the device to reconnect. Do not submit again.",
        ),
      )
    RestartObserved =>
      ("restart_observed", ("设备已重新启动。", "Device restarted."))
    NewBoot =>
      ("new_boot", ("检测到新的系统启动。", "New boot detected."))
    RestartUnknown =>
      (
        "restart_unknown",
        (
          "尚未确认设备重启。请检查有线连接和网络诊断中的恢复指引。",
          "Restart not verified. Check the wired connection and the recovery steps in Network diagnostics.",
        ),
      )
    Service(LanDhcpDns) =>
      ("lan_dns", ("有线 DHCP 和 DNS", "Wired DHCP and DNS"))
    Service(WirelessDhcpDns) =>
      ("wifi_dns", ("无线 DHCP 和 DNS", "Wireless DHCP and DNS"))
    Service(ManagementProxy) =>
      ("management_proxy", ("管理页面", "Management page"))
    Service(Forwarding) => ("forwarding", ("IPv4 转发", "IPv4 forwarding"))
    Service(AccessPoint) =>
      ("access_point", ("无线接入点", "Wireless access point"))
    ServiceDrifted(name~) =>
      (
        "service_drifted",
        (
          "\{name} 尚未恢复，设备将自动重试。",
          "\{name} has not recovered. The router will retry.",
        ),
      )
    ServiceUnknown(name~) =>
      (
        "service_unknown",
        ("暂时无法确认\{name}的状态。", "Could not check \{name}."),
      )
    DnsTimeout(Wired) =>
      (
        "wired_dns_timeout",
        ("有线 DNS 检查超时。", "The wired DNS check timed out."),
      )
    DnsTimeout(Wireless) =>
      (
        "wifi_dns_timeout",
        ("无线 DNS 检查超时。", "The wireless DNS check timed out."),
      )
    DnsTitle(Wired) => ("dns_wired", ("有线 DNS", "Wired DNS"))
    DnsTitle(Wireless) => ("dns_wireless", ("无线 DNS", "Wireless DNS"))
    DnsLocal(Ready) =>
      ("dns_ready", ("本地服务就绪", "Local service ready"))
    DnsLocal(Disabled) => ("dns_disabled", ("已停用", "Disabled"))
    DnsLocal(Drifted) =>
      ("dns_down", ("本地服务不可用", "Local service down"))
    DnsLocal(TimedOut) =>
      ("dns_timeout", ("本地检查超时", "Local check timed out"))
    DnsLocal(Unknown) =>
      ("dns_unknown", ("本地状态未知", "Local status unknown"))
    DnsUnavailable =>
      ("dns_unavailable", ("观测数据不可用", "Readings unavailable"))
    DnsLocalOnly => ("dns_local_only", ("仅限本地解析", "Local only"))
    DnsNoResolver =>
      ("dns_no_resolver", ("无上游服务器", "No upstream server"))
    DnsUpstream(None) =>
      (
        "dns_no_result",
        ("暂无近期上游结果", "No recent upstream result"),
      )
    DnsUpstream(Some(Answer)) =>
      ("dns_answer", ("上游已应答", "Upstream answered"))
    DnsUpstream(Some(Timeout)) =>
      ("dns_upstream_timeout", ("上游超时", "Upstream timed out"))
    DnsUpstream(Some(Servfail)) =>
      ("dns_servfail", ("上游故障 (SERVFAIL)", "Upstream error (SERVFAIL)"))
    DnsUpstream(Some(Refused)) =>
      ("dns_refused", ("上游拒绝 (REFUSED)", "Upstream refused (REFUSED)"))
    DnsUpstream(Some(OtherFailure)) =>
      ("dns_failure", ("上游查询失败", "Upstream query failed"))
    DnsPeriod =>
      (
        "dns_period",
        ("本次 DNS 服务启动以来", "Since this DNS service started"),
      )
    DnsNoCounts =>
      ("dns_no_counts", ("暂无统计数据", "Counts unavailable"))
    DnsNotReported => ("dns_not_reported", ("未上报", "Not reported"))
    DnsCount(metric) => {
      let labels = match metric {
        Queries => ("查询总数", "Queries")
        LocalHits => ("本地命中", "Local hits")
        CacheHits => ("缓存命中", "Cache hits")
        CapacityRejections =>
          ("本地过载拒绝", "Local overload rejections")
        Forwarded => ("上游成功应答", "Successful upstream replies")
        Timeouts => ("上游超时", "Upstream timeouts")
        Servfail => ("上游故障 (SERVFAIL)", "Upstream SERVFAIL")
        Refused => ("上游拒绝 (REFUSED)", "Upstream REFUSED")
        OtherFailures => ("其他上游错误", "Other upstream errors")
        AlternateAttempts =>
          ("尝试备用服务器", "Alternate server attempts")
        AlternateSuccesses =>
          ("备用服务器成功应答", "Successful alternate replies")
      }
      ("dns_count_" + metric.name(), labels)
    }
    ServiceStale(name~) =>
      (
        "service_stale",
        (
          "\{name} 的检查结果已过期。",
          "The last check for \{name} is stale.",
        ),
      )
    Theme => ("theme", ("切换深色模式", "Toggle dark mode"))
    Help => ("help", ("看板说明", "Dashboard help"))
    Device => ("device", ("设备信息", "Device"))
    Hostname => ("hostname", ("主机名", "Hostname"))
    Copy => ("copy", ("复制主机名", "Copy hostname"))
    Uptime => ("uptime", ("运行时间", "Uptime"))
    Usage => ("usage", ("使用率", "In use"))
    Total => ("total", ("总内存", "Total"))
    Used => ("used", ("已用", "Used"))
    Available => ("available", ("可用", "Available"))
    Memory => ("memory", ("内存使用", "Memory"))
    MemoryHelp =>
      ("memory_help", ("内存统计说明", "How memory is measured"))
    MemoryInfo =>
      (
        "memory_info",
        (
          "已用内存按总内存减去可用内存估算。可用内存包含系统可回收的缓存。",
          "Used memory is total minus available memory. Available memory includes reclaimable caches.",
        ),
      )
    Period =>
      ("period", ("查看最近的内存用量", "Memory history range"))
    Minutes(minutes~) => ("minutes", ("\{minutes} 分钟", "\{minutes} min"))
    Close => ("close", ("关闭", "Close"))
    HostInfo =>
      (
        "host_info",
        (
          "看板显示运行 OpenLepus Router 服务的 Linux 主机数据。设备插图仅作示意。",
          "Readings come from the Linux host running OpenLepus Router. The device image is illustrative.",
        ),
      )
    Interruptions => ("interruptions", ("数据中断", "Connection loss"))
    RecoveryInfo =>
      (
        "recovery_info",
        (
          "连接中断后会保留上次读数，重连成功后恢复显示。",
          "The last readings stay on screen until the connection resumes.",
        ),
      )
    Trend => ("trend", ("内存趋势", "Memory trend"))
    TrendInfo =>
      (
        "trend_info",
        (
          "图表展开时记录读数，最多保留最近 \{MEMORY_HISTORY_MINUTES} 分钟。纵轴随用量自动缩放。轻触曲线、移动鼠标或按左右方向键查看采样值。重新加载会清空历史。",
          "The chart records samples while open and keeps up to \{MEMORY_HISTORY_MINUTES} minutes of history. The vertical axis scales with usage. Tap, move the pointer or use the arrow keys to inspect samples. Reloading clears the history.",
        ),
      )
    PageTitle =>
      (
        "page_title",
        ("系统概览 · OpenLepus Router", "Overview · OpenLepus Router"),
      )
    LiveSession =>
      (
        "live_session",
        (
          "Live 内存模式 · 重启后设备身份、密钥、设置和租约将丢失。",
          "Live mode · Device identity, keys, settings and leases are lost on restart.",
        ),
      )
    NetworkOverview =>
      ("network_overview", ("网络概览", "Network overview"))
    NetworkInfo =>
      (
        "network_info",
        (
          "网关响应表明路由器能到达上游网关。此处未检测互联网连通性。有线 DHCP 租约可能在设备离线后仍有效。无线列表仅显示当前关联的设备。",
          "A gateway reply confirms reachability to the next hop. Internet access is untested. A wired DHCP lease can outlast a connection. Wi-Fi shows currently associated stations.",
        ),
      )
    Live => ("live", ("实时", "Live"))
    Resources => ("resources", ("系统信息", "System information"))
    HardwareInfo => ("hardware_info", ("硬件", "Hardware"))
    KernelVersion => ("kernel_version", ("内核", "Kernel"))
    RateTitle => ("rate_title", ("WAN 流量", "WAN traffic"))
    RateInfo =>
      (
        "rate_info",
        (
          "下载和上传速率由路由器根据两次采样的字节差和时间差计算。图中保留最近 \{TRAFFIC_SECONDS} 秒。轻触曲线或按方向键查看采样值。暂停仅影响流量显示，试用倒计时仍在继续。",
          "The router measures download and upload rates between WAN counter readings. The plot keeps the last \{TRAFFIC_SECONDS} seconds. Tap or use the arrow keys to inspect a sample. Pausing the chart leaves trial deadlines running.",
        ),
      )
    RateLabel(Download) => ("download", ("下载", "Download"))
    RateLabel(Upload) => ("upload", ("上传", "Upload"))
    InspectRate =>
      ("inspect_rate", ("查看流量采样", "Inspect traffic samples"))
    PauseTraffic => ("pause_traffic", ("暂停", "Pause"))
    ResumeTraffic => ("resume_traffic", ("继续实时", "Resume live"))
    NoRate =>
      ("no_rate", ("等待下一次采样", "Waiting for the next sample"))
    RateSpan(seconds~) =>
      ("rate_span", ("\{seconds} 秒前", "\{seconds} s ago"))
    Current => ("current", ("现在", "Now"))
    Paused => ("paused", ("已暂停", "Paused"))
    Review(Wireless) => ("review_wifi", ("无线试用", "Wi-Fi trial"))
    Review(Wired) => ("review_wired", ("有线试用", "Wired trial"))
    Review(System) => ("review_system", ("系统试用", "System trial"))
    DeadlineShort(seconds~) =>
      ("deadline_short", ("\{seconds} 秒", "\{seconds} s"))
    Overview => ("overview", ("系统概览", "Overview"))
    Loading => ("loading", ("正在加载", "Loading…"))
    DashboardUpdated =>
      (
        "dashboard_updated",
        (
          "管理界面已更新。请先处理未保存的更改，再刷新页面。",
          "The dashboard has changed. Review unsaved changes before reloading.",
        ),
      )
    Admin => ("admin", ("局域网管理", "LAN admin"))
    Guest => ("guest", ("客体只读", "Guest view"))
    Host => ("host", ("本机只读", "Host view"))
    UsedMemory => ("used_memory", ("已用内存", "Used memory"))
    Inspect => ("inspect", ("查看内存采样", "Inspect memory samples"))
    Waiting => ("waiting", ("等待数据", "Waiting for data"))
    WaitingMemory =>
      ("waiting_memory", ("等待内存读数", "Waiting for memory readings"))
    Wan => ("wan", ("外网 WAN", "WAN"))
    Lan => ("lan", ("局域网 LAN", "LAN"))
    Checking => ("checking", ("检测中", "Checking…"))
    Local => ("local", ("本地管理", "Local access"))
    Leases => ("leases", ("有线 DHCP 租约", "Wired DHCP leases"))
    Reading => ("reading", ("正在读取", "Reading…"))
    Settings => ("settings", ("设置", "Settings"))
    WanIp => ("wan_ip", ("外网 IPv4 地址", "WAN IPv4 address"))
    WanDhcp =>
      (
        "wan_dhcp",
        ("通过 DHCP 获取外网设置", "Obtain WAN settings via DHCP"),
      )
    WanSource(Static) => ("wan_static", ("静态", "Static"))
    WanSource(Waiting) =>
      ("wan_waiting", ("DHCP · 等待中", "DHCP · Waiting"))
    WanSource(Bound) => ("wan_bound", ("DHCP · 已获取", "DHCP · Bound"))
    WanSource(Expired) =>
      ("wan_expired", ("DHCP · 已失效", "DHCP · Expired"))
    WanPrefix =>
      ("wan_prefix_label", ("外网前缀长度", "WAN prefix length"))
    Gateway => ("gateway", ("上游网关", "Upstream gateway"))
    Resolver => ("resolver", ("上游 DNS 地址", "Upstream DNS address"))
    LanIp => ("lan_ip", ("局域网管理地址", "LAN management address"))
    LanPrefix =>
      ("lan_prefix_label", ("局域网前缀长度", "LAN prefix length"))
    PoolStart => ("pool_start", ("地址池起点", "Pool start"))
    PoolEnd => ("pool_end", ("地址池终点", "Pool end"))
    Wired => ("wired", ("有线网络", "Wired network"))
    WiredSettings =>
      ("wired_settings", ("有线网络设置", "Wired network settings"))
    Setup => ("setup", ("首次设置", "Set up this router"))
    SetupEdit => ("setup_edit", ("设置管理地址", "Set LAN address"))
    SetupGuide =>
      (
        "setup_guide",
        (
          "保持连接 LAN 口，无需接入外网。保留当前管理地址，或在同一子网内选择 DHCP 地址池外的空闲地址，然后点“试用设置”。",
          "Stay connected to LAN. No internet connection is needed. Keep this address or choose a free address in the same subnet outside the DHCP pool. Select “Try settings”.",
        ),
      )
    SetupReview =>
      (
        "setup_review",
        (
          "确认管理页面能正常打开后，点“确认保存”完成设置。",
          "If this page works at the trial address, select “Confirm and save” to finish setup.",
        ),
      )
    SetupReconnect =>
      (
        "setup_reconnect",
        (
          "重新连接 LAN 口，自动获取地址后打开新网址。核对原证书指纹，再确认保存。如有设置卡，可用卡上的信息核对。",
          "Reconnect the LAN cable and open the new address. Check the original certificate fingerprint, then confirm the change. Use your setup card if available.",
        ),
      )
    SetupRelay =>
      (
        "setup_relay",
        (
          "使用本机转发时请保留本页，重连后确认保存。若转发固定在原地址，请等待自动恢复。",
          "With local forwarding, confirm after this page reconnects. A fixed relay reconnects only after rollback.",
        ),
      )
    SetupFallback =>
      (
        "setup_fallback",
        (
          "若试用超时，请重新连接原地址。", "If the trial expires, return to the original address.",
        ),
      )
    WiredInfo =>
      (
        "wired_info",
        (
          "局域网设备通过 DHCP 获取网关和 DNS，均指向管理地址。试用后请在 \{@model.NETWORK_TRIAL_SECONDS} 秒内通过新管理地址确认，否则自动恢复。",
          "DHCP clients use the management address for their gateway and DNS. Confirm at the new address within \{@model.NETWORK_TRIAL_SECONDS} seconds or changes will revert.",
        ),
      )
    AllowHttp =>
      (
        "allow_http",
        (
          " 允许局域网访问上游 HTTP（TCP 80）", " Allow outbound HTTP from LAN (TCP 80)",
        ),
      )
    Apply => ("apply", ("试用设置", "Try settings"))
    Confirm => ("confirm", ("确认保存", "Confirm and save"))
    Wireless => ("wireless", ("无线网络", "Wireless"))
    WifiSettings => ("wifi_settings", ("无线设置", "Wireless settings"))
    NoClients =>
      ("no_clients", ("暂无关联设备", "No associated stations"))
    Ssid => ("ssid", ("网络名称", "Network name"))
    Password =>
      (
        "password",
        (
          "新密码（留空保留原密码）", "New password (leave blank to keep)",
        ),
      )
    EnableWifi => ("enable_wifi", (" 启用无线网络", " Enable wireless"))
    WifiInfo =>
      (
        "wifi_info",
        (
          "模拟接入点 · WPA2 · 2.4 GHz · 仅允许访问实验上游。试用后请在 \{@model.NETWORK_TRIAL_SECONDS} 秒内确认。",
          "Simulated access point · WPA2 · 2.4 GHz · Lab upstream only. Confirm within \{@model.NETWORK_TRIAL_SECONDS} seconds.",
        ),
      )
    WifiApply => ("wifi_apply", ("试用无线设置", "Try wireless settings"))
    UploadBar => ("upload_bar", ("上传进度", "Browser upload"))
    WriteBar => ("write_bar", ("设备写入进度", "Device write progress"))
    Update => ("update", ("系统更新", "System update"))
    DiskSample =>
      (
        "disk_sample",
        ("只读检查系统盘", "Check system disk (read-only)"),
      )
    DiskSampling =>
      ("disk_sampling", ("正在读取系统盘…", "Reading system disk…"))
    DiskUnavailable =>
      (
        "disk_unavailable",
        ("暂时无法检查系统盘", "System disk check unavailable"),
      )
    DiskDenied =>
      ("disk_denied", ("无权读取系统盘", "System disk access denied"))
    DiskUnsupportedProfile =>
      (
        "disk_unsupported_profile",
        (
          "此系统不支持磁盘检查", "Disk checks are unavailable on this system",
        ),
      )
    DiskUnverified =>
      (
        "disk_unverified",
        (
          "抽样未识别出系统布局，无法确认磁盘为空", "No layout found in the sample. The disk may still contain data.",
        ),
      )
    BuildUnavailable =>
      ("build_unavailable", ("构建版本不可用", "Build unavailable"))
    TfBuild(label~) => ("tf_build", ("构建版本 \{label}", "Build \{label}"))
    VersionLoading =>
      ("version_loading", ("读取版本中", "Reading version…"))
    UpdateInfo =>
      (
        "update_info",
        (
          "选择适用于 ARM64 virt 的签名更新包，验证通过后将自动重启。",
          "Choose a signed update for ARM64 virt. The system will restart after verification.",
        ),
      )
    DropUpdate =>
      (
        "drop_update",
        (
          "将更新包拖到此处，或点击选择", "Drop an update file here or click to browse",
        ),
      )
    ChooseFile =>
      ("choose_file", (Locale::ZhCN.choose_file(), Locale::En.choose_file()))
    Bundle => ("bundle", ("系统更新包", "System update file"))
    Install => ("install", ("安装并重启", "Install and restart"))
    Accept => ("accept", ("确认使用此版本", "Keep this version"))
    Reset => ("reset", ("恢复出厂设置", "Factory reset"))
    ResetInfo =>
      (
        "reset_info",
        (
          "清除有线和无线配置及 DHCP 租约并重启。保留系统版本、设备身份和用户文件。重启后请访问出厂管理地址 \{@model.Settings::initial().lan}，核对原证书指纹后打开管理页面。如有设置卡，可查阅卡上的信息。输入 RESET 确认。",
          "Erase wired and wireless settings and DHCP leases, then restart. The system version, device identity and user files will remain. Reconnect at the factory LAN address \{@model.Settings::initial().lan}. Check the original certificate fingerprint before opening the dashboard. Use your setup card if available. Enter RESET to confirm.",
        ),
      )
    Erase => ("erase", ("确认清除并重启", "Erase and restart"))
    Cancel => ("cancel", ("取消", "Cancel"))
    Choose =>
      ("choose", ("请先选择更新包", "Choose an update file first."))
    Uploading =>
      ("uploading", ("正在上传并验证…", "Uploading and verifying…"))
    Recovery => ("recovery", (" · 恢复模式", " · Recovery"))
    Trial => ("trial", (" · 试用中", " · Trial"))
    Confirmed => ("confirmed", (" · 已确认", " · Confirmed"))
    UpdateDeadline(seconds~) =>
      (
        "update_deadline",
        (
          "请在 \{seconds} 秒内确认，超时自动回退。",
          "Confirm within \{seconds} s to prevent automatic rollback.",
        ),
      )
    RecoveryHint =>
      (
        "recovery_hint",
        (
          "恢复模式使用默认网络，不改动已保存配置。请选择签名更新包修复系统。",
          "Recovery uses the default network and preserves saved settings. Choose a signed update to repair the system.",
        ),
      )
    Deadline =>
      (
        "deadline",
        (
          "试用中，请确认保存。超时将自动恢复。", "Trial active. Confirm to keep the change or let it revert.",
        ),
      )
    TrialUnverified =>
      (
        "trial_unverified",
        (
          "等待控制器报告试用结果。", "Waiting for the controller to report the trial outcome.",
        ),
      )
    TrialEnded => ("trial_ended", ("试用已结束。", "Trial ended."))
    Saved => ("saved", ("设置已保存", "Settings saved."))
    Restored =>
      ("restored", ("已恢复原设置", "Previous settings restored."))
    Collapse => ("collapse", ("收起", "Collapse"))
    OneDay(days~, clock~) =>
      ("one_day", ("\{days} 天 \{clock}", "\{days} day \{clock}"))
    Days(days~, clock~) =>
      ("days", ("\{days} 天 \{clock}", "\{days} days \{clock}"))
    Updated(time~) => ("updated", ("更新于 \{time}", "Updated \{time}"))
    Stale =>
      ("stale", ("数据已过期，正在重试", "Stale data. Retrying…"))
    Retry =>
      ("retry", ("数据不可用，正在重试", "No data. Retrying…"))
    GatewayReply => ("gateway_reply", ("网关可达", "Gateway reachable"))
    NoGatewayReply =>
      ("no_gateway_reply", ("网关无响应", "No gateway reply"))
    GatewayUnknown =>
      ("gateway_unknown", ("网关状态未知", "Gateway unknown"))
    GatewayPing => ("gateway_ping", ("网关 Ping", "Gateway ping"))
    InternetUnverified =>
      (
        "internet_unverified",
        ("公网连通性未验证", "Internet access unverified"),
      )
    JustNow => ("just_now", ("刚刚", "Just now"))
    AgeUnknown => ("age_unknown", ("观测时间未知", "Time unknown"))
    EvidenceStale(seconds~) =>
      (
        "evidence_stale",
        ("已过期 · \{seconds} 秒前", "Stale · \{seconds} s ago"),
      )
    Traffic(rx~, tx~) =>
      ("traffic", ("接收 \{rx}\n发送 \{tx}", "Received \{rx}\nSent \{tx}"))
    Unknown => ("unknown", ("未知设备", "Unknown device"))
    TimeLeft(time~) => ("lease_remaining", ("剩余 \{time}", "\{time} left"))
    ShowAll => ("show_all", ("查看全部", "Show all"))
    LastKnown => ("last_known", ("上次观测", "Last reading"))
    Pool(first~, last~) =>
      ("pool", ("地址池 \{first} – \{last}", "Pool \{first} – \{last}"))
    LeaseStorage(Loading) =>
      (
        "leases_loading",
        ("正在读取已保存的租约", "Loading saved leases…"),
      )
    LeaseStorage(Ready) =>
      ("leases_ready", ("租约存储正常", "Lease storage ready"))
    LeaseStorage(ReadOnly) =>
      (
        "leases_read_only",
        ("租约存储为只读", "Lease storage is read-only."),
      )
    LeaseStorage(Invalid) =>
      (
        "leases_invalid",
        ("已保存的租约无效", "Saved lease data is invalid."),
      )
    LeaseStorage(Failed) =>
      ("leases_failed", ("租约存储故障", "Lease storage failed."))
    LeaseStorageUnknown =>
      (
        "leases_unknown",
        ("无法确认租约存储状态", "Lease storage status unknown"),
      )
    PoolUsage(p) =>
      (
        "pool_usage",
        (
          "可用 \{p.available} / \{p.total} · 已租用 \{p.bound} · 待确认 \{p.offered} · 冲突 \{p.declined} · 暂留 \{p.held}",
          "\{p.available} of \{p.total} available · Leased \{p.bound} · Offered \{p.offered} · Conflicts \{p.declined} · Held \{p.held}",
        ),
      )
    PoolUnknown =>
      ("pool_unknown", ("地址池用量未知", "DHCP pool usage unknown"))
    PoolEmpty =>
      (
        "pool_empty",
        (
          "DHCP 地址池已无可用地址。", "No free DHCP addresses remain.",
        ),
      )
    AddressConflicts =>
      (
        "address_conflicts",
        (
          "检测到地址冲突，已暂停分配冲突地址。", "DHCP has temporarily blocked addresses reported in use.",
        ),
      )
    Reservations => ("reservations", ("DHCP 地址预留", "DHCP reservations"))
    ReservationHelp =>
      (
        "reservation_help",
        (
          "为设备的 MAC 地址指定地址池内的固定 IP。最多可预留 \{@model.MAX_RESERVATIONS} 个地址。",
          "Assign a fixed IP from the pool to a device’s MAC address. Reserve up to \{@model.MAX_RESERVATIONS} addresses.",
        ),
      )
    SavedReservations =>
      (
        "saved_reservations",
        (
          "当前 DHCP 服务仅支持保留或删除已保存的预留，不能新增或修改。",
          "With this DHCP service, you can only keep or remove saved reservations. You can’t add or edit them.",
        ),
      )
    ReservationMac => ("reservation_mac", ("MAC 地址", "MAC address"))
    ReservationIp =>
      ("reservation_ip", ("预留 IP 地址", "Reserved IP address"))
    AddReservation =>
      ("add_reservation", ("添加地址预留", "Add reservation"))
    RemoveReservation => ("remove_reservation", ("删除", "Remove"))
    ReservationField(label~, index~) =>
      (
        "reservation_field",
        (
          "\{label}，第 \{index} 条地址预留",
          "\{label}, reservation \{index}",
        ),
      )
    NoLeases => ("no_leases", ("暂无有线租约", "No wired leases"))
    LeaseInfo =>
      (
        "lease_info",
        ("租约不能证明设备在线", "A lease can outlast a connection"),
      )
    LeasesUnavailable =>
      ("leases_unavailable", ("无法读取租约", "Lease table unavailable"))
    LeaseExpired => ("lease_expired", ("已过期", "Expired"))
    LeaseUnlimited => ("lease_unlimited", ("永久租约", "No expiry"))
    LeaseUnknown => ("lease_unknown", ("有效期未知", "Expiry unknown"))
    Copied => ("copied", ("已复制主机名", "Hostname copied"))
    CopyFailed =>
      (
        "copy_failed",
        (
          "复制失败，请手动选择主机名", "Copy failed. Select the hostname manually.",
        ),
      )
    WifiUnknown => ("wifi_unknown", ("状态不可用", "Status unavailable"))
    Inventory => ("inventory", ("硬件清单", "Radio inventory"))
    RadioSource => ("radio_source", ("接入点", "Access point"))
    RadioAbsent =>
      ("radio_absent", ("未检测到无线设备", "No radio detected"))
    RadioReady => ("radio_ready", ("已就绪", "Ready"))
    RadioUnready => ("radio_unready", ("未就绪", "Not ready"))
    Disabled => ("disabled", ("已停用", "Disabled"))
    Associated => ("associated", ("已关联 · ", "Associated · "))
    StationsUnknown =>
      (
        "stations_unknown",
        ("关联列表不可用", "Station list unavailable"),
      )
    RecordSeconds(seconds~) =>
      ("record_seconds", ("已记录 \{seconds} 秒", "Recorded \{seconds} s"))
    RecordMinutes(minutes~, seconds~) =>
      (
        "record_minutes",
        (
          "已记录 \{minutes} 分 \{seconds} 秒",
          "Recorded \{minutes} min \{seconds} s",
        ),
      )
    Next => ("next", ("等待下一次更新", "Waiting for the next reading"))
    Sample(time~, value~) =>
      ("sample", ("\{time}，已用 \{value}", "\{time}, \{value} used"))
    LostUpdate => ("lost_update", transfer_message(Interrupted))
    Lost =>
      (
        "lost",
        (
          "连接已中断，请检查管理地址", "Connection lost. Check the management address.",
        ),
      )
    SwitchLanguage =>
      ("switch_language", ("切换到英文", "Switch to Simplified Chinese"))
    Language => ("language", ("EN", "中文"))
    Problem(WanRange) =>
      (
        "wan_range",
        (
          "请使用外网子网内可用的 IPv4 主机地址", "Use a valid host IPv4 address in the WAN subnet.",
        ),
      )
    Problem(WanPrefix) =>
      (
        "wan_prefix",
        (
          "外网前缀长度须为 1 至 30 的整数", "Enter a WAN prefix length from 1 to 30.",
        ),
      )
    Problem(WanGateway) =>
      (
        "wan_gateway",
        (
          "网关须为外网子网内的另一个可用地址", "Use a different host address in the WAN subnet for the gateway.",
        ),
      )
    Problem(LanRange) =>
      (
        "lan_range",
        (
          "请使用局域网子网内可用的 IPv4 主机地址", "Use a valid host IPv4 address in the LAN subnet.",
        ),
      )
    Problem(LanPrefix) =>
      (
        "lan_prefix",
        (
          "局域网前缀长度须为 1 至 30 的整数", "Enter a LAN prefix length from 1 to 30.",
        ),
      )
    Problem(NetworkOverlap) =>
      (
        "network_overlap",
        (
          "外网、局域网和无线子网不能重叠", "WAN, LAN and wireless subnets must not overlap.",
        ),
      )
    Problem(ResolverInvalid) =>
      (
        "resolver_invalid",
        (
          "请使用可通过外网访问的上游 DNS 地址", "Use an upstream DNS address reachable through the WAN.",
        ),
      )
    Problem(PoolSubnet) =>
      (
        "pool_subnet",
        (
          "地址池须在局域网子网的可用地址范围内", "Use only host addresses in the LAN subnet for the DHCP pool.",
        ),
      )
    Problem(PoolOrder) =>
      (
        "pool_order",
        (
          "地址池起点不能大于终点", "The pool start must not exceed the end.",
        ),
      )
    Problem(PoolConflict) =>
      (
        "pool_conflict",
        (
          "地址池不能包含管理地址", "The DHCP pool cannot include the management address.",
        ),
      )
    Problem(ReservationInvalid) =>
      (
        "reservation_invalid",
        (
          "请输入有效的设备 MAC 地址和地址池内的 IP 地址。", "Enter a valid device MAC address and an IP address in the DHCP pool.",
        ),
      )
    Problem(ReservationDuplicate) =>
      (
        "reservation_duplicate",
        (
          "每条预留的 MAC 地址和 IP 地址都必须唯一。", "Use a different MAC address and IP address for each reservation.",
        ),
      )
    Problem(ReservationLimit) =>
      (
        "reservation_limit",
        (
          "最多可预留 \{@model.MAX_RESERVATIONS} 个地址。",
          "You can reserve up to \{@model.MAX_RESERVATIONS} addresses.",
        ),
      )
    Problem(ReservationUnavailable) =>
      (
        "reservation_unavailable",
        (
          "当前无法更改 DHCP 地址预留。", "DHCP reservations cannot be changed right now.",
        ),
      )
    Problem(ReservationConflict) =>
      (
        "reservation_conflict",
        (
          "管理地址或预留地址已被其他设备占用", "Another device is using the management or reserved address.",
        ),
      )
    Problem(SsidInvalid) =>
      (
        "ssid_invalid",
        (
          "网络名称须为 1 至 32 个 UTF-8 字节，不能包含控制字符",
          "Use 1–32 UTF-8 bytes for the network name, without control characters.",
        ),
      )
    Problem(PasswordInvalid) =>
      (
        "password_invalid",
        (
          "密码须为 8 至 63 个可打印的英文字符，不含双引号或反斜杠",
          "Use 8–63 printable ASCII characters without double quotes or backslashes.",
        ),
      )
    Notice(Unready) =>
      (
        "wifi_unready",
        ("无线服务未就绪", "Wireless service is not ready."),
      )
    Notice(Restored) =>
      (
        "wifi_restored",
        ("已恢复原无线设置", "Previous wireless settings restored."),
      )
    Notice(Saved) =>
      ("wifi_saved", ("无线设置已保存", "Wireless settings saved."))
    Notice(Reverted) =>
      (
        "wifi_reverted",
        (
          "应用失败，已恢复原无线设置", "Could not apply changes. Previous wireless settings restored.",
        ),
      )
    WifiUnavailable =>
      (
        "wifi_unavailable",
        ("无线服务不可用", "Wireless service unavailable."),
      )
    TrialExpired =>
      ("trial_expired", ("本次试用已失效", "This trial has expired."))
    Saving => ("saving", ("正在保存", "Saving…"))
    WiredApplying =>
      (
        "wired_applying",
        ("正在应用有线设置", "Applying wired settings…"),
      )
    TrialPending =>
      (
        "trial_pending",
        (
          "请先确认当前设置或等待恢复", "Confirm the current settings or wait for rollback.",
        ),
      )
    WifiFormat =>
      (
        "wifi_format",
        ("无线设置格式错误", "Invalid wireless settings format."),
      )
    WifiApplying =>
      (
        "wifi_applying",
        ("正在应用无线设置", "Applying wireless settings…"),
      )
    LocalOnly =>
      (
        "local_only",
        (
          "请从本地管理页操作", "Use the local dashboard for this operation.",
        ),
      )
    Busy =>
      ("busy", ("有操作正在进行", "Another operation is in progress."))
    CheckTrial =>
      (
        "check_trial",
        (
          "请检查管理地址和当前试用状态", "Check the management address and trial status.",
        ),
      )
    ResetToken =>
      ("reset_token", ("请输入 RESET 确认", "Enter RESET to confirm."))
    Resetting =>
      (
        "resetting",
        (
          "正在恢复出厂设置，请通过默认地址重新连接", "Restoring factory settings. Reconnect at the default address.",
        ),
      )
    UpdateExpired =>
      (
        "update_expired",
        ("确认已超时", "The confirmation deadline has passed."),
      )
    UpdateConfirmed =>
      (
        "update_confirmed",
        ("已确认当前系统", "Current system confirmed."),
      )
    WifiPending =>
      (
        "wifi_pending",
        ("请先完成无线设置", "Finish wireless setup first."),
      )
    UpdateInvalid => (@rescue.UPDATE_INVALID, transfer_message(Invalid))
    Restarting => (@rescue.UPDATE_RESTARTING, transfer_message(Restarting))
    UpdateFailed => (@rescue.UPDATE_FAILED, transfer_message(Failed))
    UpdatePending =>
      (
        "update_pending",
        ("请先完成系统更新", "Finish the system update first."),
      )
    ServiceRestartDone =>
      ("service_restart_done", ("服务已重启", "Service restarted."))
    ServiceRestartUnknown =>
      (
        "service_restart_unknown",
        (
          "无法确认重启结果，请先检查服务状态。", "Restart outcome unknown. Check service status before retrying.",
        ),
      )
    ServiceRestartUnavailable =>
      (
        "service_restart_unavailable",
        (
          "服务暂不可重启，请检查当前设置和状态。", "Service restart unavailable. Check current settings and status.",
        ),
      )
    ServiceRestartRefresh =>
      (
        "service_restart_refresh",
        ("检查可重启服务", "Check restartable services"),
      )
    ServiceRestartNetwork =>
      (
        "service_restart_network",
        ("重启网络控制器", "Restart network controller"),
      )
    ServiceRestartReviewNetwork =>
      (
        "service_restart_review_network",
        (
          "重启网络控制器？网络和管理页面会短暂断开。重连后将查询结果。",
          "Restart the network controller? Networking and this page will briefly disconnect. The page will check the result after reconnecting.",
        ),
      )
    ServiceRestartManager =>
      ("service_restart_manager", ("重启管理服务", "Restart Web manager"))
    ServiceRestartReviewManager =>
      (
        "service_restart_review_manager",
        (
          "重启管理服务？页面会短暂断开，重连后将查询结果。",
          "Restart the Web manager? This page will briefly disconnect and check the result after reconnecting.",
        ),
      )
    ServiceRestartHttps =>
      ("service_restart_https", ("重启 HTTPS", "Restart HTTPS"))
    ServiceRestartNtp => ("service_restart_ntp", ("重启 NTP", "Restart NTP"))
    ServiceRestartReviewHttps =>
      (
        "service_restart_review_https",
        (
          "重启 HTTPS 服务？管理连接会短暂中断，重连后将查询结果。",
          "Restart HTTPS? Management will briefly disconnect. This page will check the result after reconnecting.",
        ),
      )
    ServiceRestartReviewNtp =>
      (
        "service_restart_review_ntp",
        ("确认重启 NTP 时间服务？", "Restart the NTP time service?"),
      )
    ServiceRestartDns =>
      ("service_restart_dns", ("重启 LAN DNS", "Restart LAN DNS"))
    ServiceRestartDhcp =>
      ("service_restart_dhcp", ("重启 LAN DHCP", "Restart LAN DHCP"))
    ServiceRestartReviewDns =>
      (
        "service_restart_review_dns",
        ("确认重启 LAN DNS？", "Restart LAN DNS?"),
      )
    ServiceRestartReviewDhcp =>
      (
        "service_restart_review_dhcp",
        ("确认重启 LAN DHCP？", "Restart LAN DHCP?"),
      )
    ServiceRestartLoading =>
      (
        "service_restart_loading",
        ("正在检查服务…", "Checking services…"),
      )
    ServiceRestartSubmitting =>
      (
        "service_restart_submitting",
        ("正在重启服务…", "Restarting service…"),
      )
    SettingsOrigin =>
      (
        "settings_origin",
        (
          "请从管理页面提交设置", "Submit settings from the dashboard.",
        ),
      )
    SettingsLarge =>
      ("settings_large", ("设置内容过长", "Settings payload too large."))
    SettingsBusy =>
      (
        "settings_busy",
        ("有设置正在应用", "Settings are being applied."),
      )
    StorageUnavailable =>
      (
        "storage_unavailable",
        (
          "设置存储暂不可用，请稍后重试。", "Settings storage unavailable. Try again later.",
        ),
      )
    Storage(kind, state) => {
      let (key, zh, en) = match kind {
        Wired => ("wired", "有线设置", "Wired settings")
        Wireless => ("wireless", "无线设置", "Wi-Fi settings")
      }
      let message = match state {
        Ready => ("", "")
        WriteFailed =>
          (
            "\{zh}保存失败。可在试用结束前重新确认。",
            "\{en} could not be saved. Confirm again before the trial ends.",
          )
        SyncPending =>
          (
            "\{zh}尚未完成写入，正在重试。",
            "\{en} have not finished saving. Retrying.",
          )
        RestoreFailed =>
          (
            "\{zh}恢复失败，正在重试。",
            "\{en} could not be restored. Retrying.",
          )
        Restored =>
          (
            "已恢复上次确认的\{zh}。",
            "\{en} restored to the last confirmed values.",
          )
        Unknown =>
          (
            "无法确认\{zh}的存储状态。",
            "\{en} storage status is unknown.",
          )
      }
      ("storage_" + key + "_" + state.code(), message)
    }
    ControllerUnavailable =>
      (
        "controller_unavailable",
        (
          "网络控制器暂不可用，请在恢复后重试。", "Network controller unavailable. Try again when it responds.",
        ),
      )
    ControllerStale =>
      (
        "controller_stale",
        (
          "网络控制器未响应。网络设置和状态为上次记录，暂时只读。",
          "Network controller not responding. Last known settings and status are read-only.",
        ),
      )
    ControllerUnknown =>
      (
        "controller_unknown",
        (
          "无法确认网络控制器状态，暂时只读。", "Network controller status unknown. Changes are disabled.",
        ),
      )
    Reconnect =>
      (
        "reconnect",
        (
          "请通过当前管理地址重新连接", "Reconnect at the current management address.",
        ),
      )
    SettingsFormat =>
      (
        "settings_format",
        (
          "请检查设置字段及格式", "Check the settings fields and format.",
        ),
      )
    LeaseConflict =>
      (
        "lease_conflict",
        (
          "管理地址与已分配的租约冲突", "The management address conflicts with an active lease.",
        ),
      )
    Switching(address~, seconds~) =>
      (
        "switching",
        (
          "正在切换至 \{address}，请在 \{seconds} 秒内确认",
          "Switching to \{address}. Confirm within \{seconds} seconds.",
        ),
      )
    NotFound =>
      ("not_found", ("找不到请求的资源", "Resource not found."))
    Method => ("method", ("请求方法不受支持", "Method not allowed."))
    Unavailable =>
      (
        "unavailable",
        ("系统状态暂不可用", "System status unavailable."),
      )
    SettingsFailed =>
      (
        "settings_failed",
        (
          "未能处理设置，请检查当前状态", "Could not process settings. Check the current status.",
        ),
      )
    Notice(Quiet) => ("", ("", ""))
    Notice(Unknown) => Message::WifiUnknown.entry()
  }
}

///|
pub fn Message::code(self : Message) -> String {
  self.entry().0
}

///|
pub fn Message::params(self : Message) -> Map[String, String] {
  match self {
    Switching(address~, seconds~) => { "address": address, "seconds": seconds }
    _ => {}
  }
}

///|
pub fn Locale::text(self : Locale, key : Message) -> String {
  let (zh, en) = key.entry().1
  if self == En && en != "" {
    en
  } else {
    zh
  }
}
