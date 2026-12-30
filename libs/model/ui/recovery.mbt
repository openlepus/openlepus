///|
pub fn Locale::media_text(self : Locale, media : @rescue.Media) -> String {
  let (zh, en) = match media {
    Unavailable =>
      (
        "当前固件不支持磁盘访问", "Disk access unavailable in this firmware",
      )
    Missing => ("未检测到系统盘", "No system disk detected")
    Unverified => ("未发现已知磁盘布局", "No known layout detected")
    Blank => ("空白系统盘", "Blank system disk")
    Incomplete => ("发现未完成的安装", "Incomplete installation")
    Unsupported => ("不支持的磁盘布局", "Unsupported disk layout")
    Damaged => ("系统镜像头无效", "Invalid system image header")
    Recognized =>
      (
        "已识别系统布局，尚未验证镜像", "Layout recognized, images unverified",
      )
    Unreadable => ("无法读取系统盘", "Disk read failed")
    Multiple => ("检测到多个磁盘", "Multiple disks detected")
  }
  if self == En {
    en
  } else {
    zh
  }
}

///|
fn transfer_message(state : @rescue.Transfer) -> (String, String) {
  match state {
    Sending => ("正在上传", "Uploading")
    Waiting =>
      (
        "已发送，等待设备确认", "Sent. Waiting for device confirmation.",
      )
    Verifying =>
      (
        "已接收，正在核对磁盘内容", "Received. Checking disk contents.",
      )
    Writing =>
      (
        "校验通过，正在更新启动记录", "Verified. Updating boot records.",
      )
    Installed => ("安装完成，正在重启", "Installed. Restarting.")
    Restarting =>
      (
        "已校验，正在重启。请在试启动后确认", "Verified. Restarting now. Confirm after the trial boot.",
      )
    Repaired =>
      (
        "修复完成，重启后请确认试用版本", "Repaired. Confirm the trial after restart.",
      )
    Denied =>
      (
        "请确认写入磁盘并重启设备", "Confirm the disk write and restart.",
      )
    Invalid =>
      (
        "安装包校验失败，请核对机型和文件", "Package verification failed. Check the model and file.",
      )
    WrongDisk =>
      (
        "磁盘或设备资料不匹配，未写入", "Disk or device mismatch. Nothing written.",
      )
    Failed =>
      (
        "更新未完成，请检查版本", "Update incomplete. Check the system version.",
      )
    Interrupted =>
      (
        "连接中断，请检查系统版本", "Connection lost. Check the system version.",
      )
  }
}

///|
pub fn Locale::transfer_text(
  self : Locale,
  state : @rescue.Transfer,
  compact~ : Bool = false,
) -> String {
  if compact && state is (Repaired | Restarting) {
    return if self == En {
      "Updated. Check the running version after restart."
    } else {
      "写入完成，重启后请核对运行版本。"
    }
  }
  let (zh, en) = transfer_message(state)
  if self == En {
    en
  } else {
    zh
  }
}

///|
pub fn Locale::media_note(
  self : Locale,
  media : @rescue.Media,
  writable~ : Bool,
) -> String {
  let en = self == En
  let action = if writable { media.action() } else { None }
  if action is Some(Repair) {
    if en {
      "Choose a trusted .olup file to upgrade or repair the inactive slot. Settings are preserved. Use the same file to resume."
    } else {
      "选择来源可信的 .olup 文件，在备用分区升级或修复系统。设置会保留。若写入中断，请使用原文件。"
    }
  } else if action is Some(Install) {
    if en {
      "Check the target and version before installing a trusted .olup file. To resume, use the original file."
    } else {
      "选择来源可信的 .olup 文件，核对目标设备和版本后再安装。若上次安装中断，请使用原文件。"
    }
  } else if media == Unverified {
    if en {
      "This disk may still contain data. A full read checks all 145 MiB without writing."
    } else {
      "磁盘内可能仍有数据。可按需读取全部 145 MiB 内容，检查是否全为零。此操作不会写入磁盘。"
    }
  } else if en {
    "Read-only diagnostics. Linux is offline. No changes will be made to your disks."
  } else {
    "Linux 尚未启动。当前仅提供只读诊断，不会更改磁盘内容。"
  }
}

///|
pub fn Locale::stage_text(self : Locale, stage : @rescue.Stage?) -> String {
  let (zh, en) = match stage {
    None => ("正在重新连接设备…", "Reconnecting to the device…")
    Some(Idle) => return ""
    Some(Checking) =>
      ("正在检查整个磁盘…", "Checking the entire disk…")
    Some(Receiving) => ("设备正在接收镜像…", "Receiving the image…")
    Some(Writing(percent~)) =>
      (
        "正在写入系统镜像 · \{percent}%",
        "Writing system image · \{percent}%",
      )
    Some(Verifying) =>
      ("正在校验磁盘中的镜像…", "Verifying the image on disk…")
    Some(Activating) =>
      ("正在更新启动记录…", "Updating boot records…")
    Some(Restarting) => ("设备正在重启…", "Restarting the device…")
    Some(Interrupted) =>
      ("上次传输已中断", "The last transfer was interrupted.")
    Some(Rejected) =>
      ("设备已拒绝上一个镜像", "The device rejected the last image.")
    Some(WrongDisk) =>
      (
        "上次写入已取消，请检查磁盘", "Write canceled. Check the disk.",
      )
    Some(Failed) =>
      (
        "上次操作未完成，请检查磁盘", "Operation incomplete. Check the disk.",
      )
  }
  if self == En {
    en
  } else {
    zh
  }
}

///|
/// Keep the shared file picker independent of the dashboard catalogue.
/// Rescue must serve the complete JS client within one response budget.
pub fn Locale::choose_file(self : Locale) -> String {
  if self == En {
    "Choose update"
  } else {
    "选择更新包"
  }
}
