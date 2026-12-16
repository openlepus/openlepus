///|
pub(all) enum FileSystem {
  Devtmpfs
  Proc
  Sysfs
  Ext4(String, restricted~ : Bool)
}

///|
#borrow(source, target, kind)
extern "C" fn mount(
  source : Bytes,
  target : Bytes,
  kind : Bytes,
  ext4 : Bool,
  restricted : Bool,
) -> Int32 = "openlepus_mount"

///|
fn FileSystem::names(self : FileSystem) -> (String, String) {
  match self {
    Devtmpfs => ("devtmpfs", "devtmpfs")
    Proc => ("proc", "proc")
    Sysfs => ("sysfs", "sysfs")
    Ext4(source, ..) => (source, "ext4")
  }
}

///|
fn FileSystem::mounted(
  self : FileSystem,
  target : String,
  table : String,
) -> Bool raise {
  let (source, kind) = self.names()
  let mut found = false
  for row in table.split("\n") {
    guard row.split(" ").to_array() is [device, path, fs, opts, ..] &&
      path.to_owned() == target else {
      continue
    }
    let flags = opts.split(",").to_array()
    let allowed = match self {
      Ext4(_, restricted=false) => true
      Ext4(_, restricted=true) =>
        flags.contains("nosuid") &&
        flags.contains("nodev") &&
        flags.contains("noexec") &&
        flags.contains("noatime")
      _ => flags.contains("nosuid")
    }
    guard !found &&
      device.to_owned() == source &&
      fs.to_owned() == kind &&
      allowed else {
      fail("unexpected mount at \{target}")
    }
    found = true
  }
  found
}

///|
/// Reuse only an unambiguous mount with all the requested restrictions.
/// A read-only state disk can still supply the last confirmed settings.
pub fn FileSystem::ensure(
  self : FileSystem,
  target : String,
  table : String,
) -> Unit raise {
  guard !self.mounted(target, table) else { return }
  let (source, kind) = self.names()
  guard !source.contains("\u0000") && !target.contains("\u0000") else {
    fail("invalid mount path")
  }
  let err = mount(
    @utf8.encode(source + "\u0000"),
    @utf8.encode(target + "\u0000"),
    @utf8.encode(kind + "\u0000"),
    self is Ext4(_, ..),
    self is Ext4(_, restricted=true),
  )
  guard err == 0 else { fail("mount \{target} errno=\{err}") }
}
