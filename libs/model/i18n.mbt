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
fn transfer_message(state : @rescue.Transfer) -> (String, String) {
  (state.message(english=false), state.message(english=true))
}

///|
let catalog : Map[String, (String, String)] = {
  "theme": ("切换深色模式", "Toggle dark mode"),
  "help": ("看板说明", "Dashboard help"),
  "device": ("设备信息", "Device"),
  "hostname": ("主机名", "Hostname"),
  "copy": ("复制主机名", "Copy hostname"),
  "uptime": ("运行时间", "Uptime"),
  "usage": ("使用率", "In use"),
  "total": ("总内存", "Total"),
  "used": ("已用", "Used"),
  "available": ("可用", "Available"),
  "memory": ("内存使用", "Memory"),
  "memory_help": ("内存统计说明", "How memory is measured"),
  "memory_info": (
    "已用内存按总内存减去可用内存估算。可用内存包含系统可回收的缓存。",
    "Used memory is total minus available memory. Available memory includes reclaimable caches.",
  ),
  "period": ("查看最近的内存用量", "Memory history range"),
  "minutes": ("{minutes} 分钟", "{minutes} min"),
  "close": ("关闭", "Close"),
  "host_info": (
    "看板显示运行 OpenLepus OS 服务的 Linux 主机数据。设备插图仅作示意。",
    "Readings come from the Linux host running OpenLepus OS. The device image is illustrative.",
  ),
  "interruptions": ("数据中断", "Connection loss"),
  "recovery_info": (
    "连接中断后会保留上次读数，重连成功后恢复显示。", "The last readings stay on screen until the connection resumes.",
  ),
  "trend": ("内存趋势", "Memory trend"),
  "trend_info": (
    "从打开页面开始，最多保留最近 15 分钟的读数。纵轴随用量变化自动缩放。轻触曲线、移动鼠标或按左右方向键可以查看采样值。重新加载会清空历史。",
    "This page keeps up to 15 minutes of readings. The vertical axis scales with usage. Tap, move the pointer or use the arrow keys to inspect samples. Reloading clears the history.",
  ),
  "page_title": ("系统概览 · OpenLepus OS", "Overview · OpenLepus OS"),
  "overview": ("系统概览", "Overview"),
  "loading": ("正在加载", "Loading…"),
  "admin": ("局域网管理", "LAN admin"),
  "guest": ("客体只读", "Guest view"),
  "host": ("本机只读", "Host view"),
  "used_memory": ("已用内存", "Used memory"),
  "inspect": ("查看内存采样", "Inspect memory samples"),
  "waiting": ("等待数据", "Waiting for data"),
  "waiting_memory": ("等待内存读数", "Waiting for memory readings"),
  "wan": ("外网 WAN", "WAN"),
  "lan": ("局域网 LAN", "LAN"),
  "checking": ("检测中", "Checking…"),
  "local": ("本地管理", "Local access"),
  "leases": ("有线设备与 DHCP 租约", "Wired clients and DHCP leases"),
  "reading": ("正在读取", "Reading…"),
  "settings": ("设置", "Settings"),
  "wan_ip": ("外网地址 /24", "WAN address /24"),
  "gateway": ("上游网关", "Upstream gateway"),
  "lan_ip": ("管理地址 /24", "Management address /24"),
  "pool_start": ("地址池起点", "Pool start"),
  "pool_end": ("地址池终点", "Pool end"),
  "wired": ("有线网络", "Wired network"),
  "wired_settings": ("有线网络设置", "Wired network settings"),
  "wired_info": (
    "外网 192.0.2.0/24 · 局域网 10.42.x.0/24。应用后请在 30 秒内通过新地址确认，否则自动恢复。",
    "WAN 192.0.2.0/24 · LAN 10.42.x.0/24. Confirm at the new address within 30 seconds or changes will revert.",
  ),
  "allow_http": (
    " 允许局域网访问上游 HTTP（TCP 80）", " Allow outbound HTTP from LAN (TCP 80)",
  ),
  "apply": ("试用设置", "Try settings"),
  "confirm": ("确认保存", "Confirm and save"),
  "wireless": ("无线网络", "Wireless"),
  "wifi_settings": ("无线设置", "Wireless settings"),
  "no_clients": ("暂无关联设备", "No connected devices"),
  "ssid": ("网络名称", "Network name"),
  "password": (
    "新密码（留空保留原密码）", "New password (leave blank to keep)",
  ),
  "enable_wifi": (" 启用无线网络", " Enable wireless"),
  "wifi_info": (
    "模拟接入点 · WPA2 · 2.4 GHz · 仅允许访问实验上游。试用后请在 30 秒内确认。",
    "Simulated access point · WPA2 · 2.4 GHz · Lab upstream only. Confirm within 30 seconds.",
  ),
  "wifi_apply": ("试用无线设置", "Try wireless settings"),
  "update": ("系统更新", "System update"),
  "version_loading": ("读取版本中", "Reading version…"),
  "update_info": (
    "选择适用于 ARM64 virt 的签名更新包，验证通过后将自动重启。",
    "Choose a signed update for ARM64 virt. The system will restart after verification.",
  ),
  "choose_file": ("选择更新包", "Choose update"),
  "bundle": ("系统更新包", "System update file"),
  "install": ("安装并重启", "Install and restart"),
  "accept": ("确认使用此版本", "Keep this version"),
  "reset": ("恢复出厂设置", "Factory reset"),
  "reset_info": (
    "清除有线和无线配置并重启。保留版本和设备身份。输入 RESET 确认。",
    "Erase wired and wireless settings and restart. The system version and device identity will remain. Enter RESET to confirm.",
  ),
  "erase": ("确认清除并重启", "Erase and restart"),
  "cancel": ("取消", "Cancel"),
  "choose": ("请先选择更新包", "Choose an update file first."),
  "uploading": ("正在上传并验证…", "Uploading and verifying…"),
  "recovery": (" · 恢复模式", " · Recovery"),
  "trial": (" · 试用中", " · Trial"),
  "confirmed": (" · 已确认", " · Confirmed"),
  "update_deadline": (
    "请在 {seconds} 秒内确认，超时自动回退。", "Confirm within {seconds} s to prevent automatic rollback.",
  ),
  "recovery_hint": (
    "恢复模式使用默认网络，不改动已保存配置。请选择签名更新包修复系统。",
    "Recovery uses the default network and preserves saved settings. Choose a signed update to repair the system.",
  ),
  "deadline": (
    "试用中 · 请在 {seconds} 秒内确认", "Trial · Confirm within {seconds} s",
  ),
  "saved": ("设置已保存", "Settings saved."),
  "restored": ("已恢复原设置", "Previous settings restored."),
  "collapse": ("收起", "Collapse"),
  "one_day": ("{days} 天 {clock}", "{days} day {clock}"),
  "days": ("{days} 天 {clock}", "{days} days {clock}"),
  "updated": ("更新于 {time}", "Updated {time}"),
  "stale": ("数据已过期，正在重试", "Stale data. Retrying…"),
  "retry": ("数据不可用，正在重试", "No data. Retrying…"),
  "online": ("上游在线", "Upstream online"),
  "offline": ("上游离线", "Upstream offline"),
  "traffic": ("接收 {rx}\n发送 {tx}", "Received {rx}\nSent {tx}"),
  "unknown": ("未知设备", "Unknown device"),
  "lease": (
    "{name}    ·    {address}\n{mac}    ·    租约剩余 {time}", "{name}    ·    {address}\n{mac}    ·    Lease left: {time}",
  ),
  "no_leases": ("暂无租约", "No leases"),
  "copied": ("已复制主机名", "Hostname copied"),
  "copy_failed": (
    "复制失败，请手动选择主机名", "Copy failed. Select the hostname manually.",
  ),
  "wifi_unknown": ("状态不可用", "Status unavailable"),
  "enabled": ("已启用", "Enabled"),
  "disabled": ("已停用", "Disabled"),
  "connected": ("已关联 · ", "Connected · "),
  "record_seconds": ("已记录 {seconds} 秒", "Recorded {seconds} s"),
  "record_minutes": (
    "已记录 {minutes} 分 {seconds} 秒", "Recorded {minutes} min {seconds} s",
  ),
  "next": ("等待下一次更新", "Waiting for the next reading"),
  "sample": ("{time}，已用 {value}", "{time}, {value} used"),
  "load_failed": (
    "页面加载失败，请检查浏览器的 Wasm-GC 支持并重新加载", "Page failed to load. Check browser support for Wasm-GC and reload.",
  ),
  "lost_update": transfer_message(Interrupted),
  "lost": (
    "连接已中断，请检查管理地址", "Connection lost. Check the management address.",
  ),
  "switch_language": ("切换到英文", "Switch to Simplified Chinese"),
  "language": ("EN", "中文"),
  "wan_range": (
    "外网地址与网关须在 192.0.2.0/24 内", "The WAN address and gateway must be in 192.0.2.0/24.",
  ),
  "wan_gateway": (
    "外网地址不能与网关相同", "The WAN address must differ from the gateway.",
  ),
  "lan_range": (
    "局域网地址须为 10.42.x.1 至 10.42.x.254", "Use a LAN address between 10.42.x.1 and 10.42.x.254.",
  ),
  "pool_subnet": (
    "地址池必须与局域网地址处于同一 /24 子网", "The pool must be in the same /24 subnet as the LAN address.",
  ),
  "pool_order": (
    "地址池起点不能大于终点", "The pool start must not exceed the end.",
  ),
  "pool_conflict": (
    "地址池不能包含管理地址", "The DHCP pool cannot include the management address.",
  ),
  "ssid_invalid": (
    "网络名称须为 1 至 32 个 UTF-8 字节，不能包含控制字符", "Use 1–32 UTF-8 bytes for the network name, without control characters.",
  ),
  "password_invalid": (
    "密码须为 8 至 63 个可打印的英文字符，不含双引号或反斜杠",
    "Use 8–63 printable ASCII characters without double quotes or backslashes.",
  ),
  "wifi_unready": ("无线服务未就绪", "Wireless service is not ready."),
  "wifi_restored": (
    "已恢复原无线设置", "Previous wireless settings restored.",
  ),
  "wifi_saved": ("无线设置已保存", "Wireless settings saved."),
  "wifi_reverted": (
    "应用失败，已恢复原无线设置", "Could not apply changes. Previous wireless settings restored.",
  ),
  "wifi_unavailable": ("无线服务不可用", "Wireless service unavailable."),
  "trial_expired": ("本次试用已失效", "This trial has expired."),
  "saving": ("正在保存", "Saving…"),
  "trial_pending": (
    "请先确认当前设置或等待恢复", "Confirm the current settings or wait for rollback.",
  ),
  "wifi_format": (
    "无线设置格式错误", "Invalid wireless settings format.",
  ),
  "wifi_applying": ("正在应用无线设置", "Applying wireless settings…"),
  "local_only": (
    "请从本地管理页操作", "Use the local dashboard for this operation.",
  ),
  "busy": ("有操作正在进行", "Another operation is in progress."),
  "check_trial": (
    "请检查管理地址和当前试用状态", "Check the management address and trial status.",
  ),
  "reset_token": ("请输入 RESET 确认", "Enter RESET to confirm."),
  "resetting": (
    "正在恢复出厂设置，请通过默认地址重新连接", "Restoring factory settings. Reconnect at the default address.",
  ),
  "update_expired": ("确认已超时", "The confirmation deadline has passed."),
  "update_confirmed": ("已确认当前系统", "Current system confirmed."),
  "wifi_pending": ("请先完成无线设置", "Finish wireless setup first."),
  "update_invalid": transfer_message(Invalid),
  "restarting": (
    "已校验，正在重启。请在试启动后确认", "Verified. Restarting now. Confirm after the trial boot.",
  ),
  "update_failed": transfer_message(Failed),
  "update_pending": (
    "请先完成系统更新", "Finish the system update first.",
  ),
  "settings_origin": (
    "请从管理页面提交设置", "Submit settings from the dashboard.",
  ),
  "settings_large": ("设置内容过长", "Settings payload too large."),
  "settings_busy": ("有设置正在应用", "Settings are being applied."),
  "reconnect": (
    "请通过当前管理地址重新连接", "Reconnect at the current management address.",
  ),
  "settings_format": (
    "请检查设置字段及格式", "Check the settings fields and format.",
  ),
  "lease_conflict": (
    "管理地址与已分配的租约冲突", "The management address conflicts with an active lease.",
  ),
  "switching": (
    "正在切换至 {address}，请在 {seconds} 秒内确认", "Switching to {address}. Confirm within {seconds} seconds.",
  ),
  "not_found": ("找不到请求的资源", "Resource not found."),
  "method": ("请求方法不受支持", "Method not allowed."),
  "unavailable": ("系统状态暂不可用", "System status unavailable."),
  "settings_failed": (
    "未能处理设置，请检查当前状态", "Could not process settings. Check the current status.",
  ),
}

///|
/// Substitute once so a value containing braces can never expand another parameter.
pub fn Locale::text(
  self : Locale,
  key : String,
  params~ : Map[String, String] = {},
) -> String {
  guard catalog.get(key) is Some((zh, en)) else { return "暂无提示信息" }
  let template = if self == En && en != "" { en } else { zh }
  if !template.contains("{") {
    return template
  }
  let out = StringBuilder()
  let mut rest = template[:]
  while rest.before("{") is Some(prefix) {
    out.write_string(prefix.to_owned())
    rest = rest.after("{").unwrap()
    guard rest.before("}") is Some(name) &&
      params.get(name.to_owned()) is Some(value) else {
      return "暂无提示信息"
    }
    out.write_string(value)
    rest = rest.after("}").unwrap()
  }
  out.write_string(rest.to_owned())
  out.to_string()
}
