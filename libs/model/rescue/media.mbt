///|
/// Read-only diagnosis. No value here grants permission to write.
#derive(Eq, Debug)
pub(all) enum Media {
  Missing
  Unverified
  Blank
  Incomplete
  Unsupported
  Damaged
  Recognized
  Unreadable
  Multiple
}

///|
pub fn Media::code(self : Media) -> String {
  match self {
    Missing => "missing"
    Unverified => "unverified"
    Blank => "blank"
    Incomplete => "incomplete"
    Unsupported => "unsupported"
    Damaged => "damaged"
    Recognized => "recognized"
    Unreadable => "unreadable"
    Multiple => "multiple"
  }
}

///|
pub fn Media::message(self : Media, english~ : Bool) -> String {
  let (zh, en) = match self {
    Missing => ("未检测到系统盘", "No system disk detected")
    Unverified => ("未发现已知磁盘布局", "No known layout detected")
    Blank => ("空白系统盘", "Blank system disk")
    Incomplete => ("发现未完成的安装", "Incomplete installation")
    Unsupported => ("不支持的磁盘布局", "Unsupported disk layout")
    Damaged =>
      (
        "两个系统槽均无有效镜像头", "Neither slot has a valid image header",
      )
    Recognized =>
      (
        "已识别系统布局，尚未验证镜像", "Layout recognized, images unverified",
      )
    Unreadable => ("无法读取系统盘", "Disk read failed")
    Multiple => ("检测到多个磁盘", "Multiple disks detected")
  }
  if english {
    en
  } else {
    zh
  }
}

///|
fn word(data : Bytes, pos : Int32) -> Int32 {
  let mut n = 0
  for i = 3; i >= 0; i = i - 1 {
    n = (n << 8) | data[pos + i].to_int()
  }
  n
}

///|
/// Only the 145 MiB virt-a64 MBR layout is understood here.
/// Sector 10 identifies the new format independently of either boot slot.
pub fn supported(mbr : Bytes, marker : Bytes) -> Bool {
  guard mbr.length() == 512 &&
    marker.length() == 512 &&
    marker[:12] == b"OLRCvirt-a64"[:] &&
    mbr[510:] == b"\x55\xaa"[:] else {
    return false
  }
  for i, entry in [(2048, 32768), (34816, 65536), (100352, 196608)] {
    let off = 446 + i * 16
    if mbr[off + 4] != 0x83 ||
      word(mbr, off + 8) != entry.0 ||
      word(mbr, off + 12) != entry.1 {
      return false
    }
  }
  mbr[494:510] == Bytes::make(16, 0)[:]
}

///|
pub fn has_header(header : Bytes) -> Bool {
  guard header.length() == 512 &&
    header[:4] == b"OLST"[:] &&
    header[12:20] == b"virt-a64"[:] else {
    return false
  }
  let k = word(header, 4)
  let r = word(header, 8)
  k > 0 && k <= 16777216 && r > 0 && r <= 32505856 && r % 512 == 0
}

///|
/// UI capability only. The installer independently probes the board and disk.
pub fn Media::action(self : Media) -> Int32 {
  match self {
    Blank | Incomplete => 1
    Recognized | Damaged => 2
    _ => 0
  }
}
