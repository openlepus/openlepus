///|
#derive(Eq, Debug)
pub(all) enum Transfer {
  Sending
  Waiting
  Verifying
  Writing
  Installed
  Repaired
  Denied
  Invalid
  WrongDisk
  Failed
  Interrupted
}

///|
pub fn Transfer::parse(code : String) -> Transfer {
  match code {
    "received" => Verifying
    "verified" => Writing
    "installed" => Installed
    "repaired" => Repaired
    "denied" => Denied
    "update_invalid" => Invalid
    "wrong_disk" => WrongDisk
    "update_failed" => Failed
    _ => Interrupted
  }
}

///|
pub fn Transfer::message(self : Transfer, english~ : Bool) -> String {
  let (zh, en) = match self {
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
    Repaired =>
      (
        "修复完成，重启后请确认试用版本", "Repaired. Confirm the trial after restart.",
      )
    Denied =>
      (
        "请核对授权码和操作", "Check the authorization code and action.",
      )
    Invalid =>
      (
        "机型、签名或镜像内容不正确", "Invalid device model, signature or image.",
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
  if english {
    en
  } else {
    zh
  }
}
