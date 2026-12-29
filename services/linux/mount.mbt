///|
pub(all) enum FileSystem {
  Devtmpfs
  LiveState
  Proc
  Sysfs
  SquashFS(String)
  Ext4(String, restricted~ : Bool)
}

///|
// Linux LP64. Borrow the NUL-terminated names and keep optional mount data alive for the call.
#borrow(source, target, kind, data)
extern "C" fn mount_raw(
  source : Bytes,
  target : Bytes,
  kind : Bytes,
  flags : UInt64,
  data : Bytes?,
) -> Int32 = "mount"

///|
// Linux mount flags and errno values shared by x86-64 and ARM64.
const MS_RDONLY = 1UL

///|
const MS_NOSUID = 2UL

///|
const MS_NODEV = 4UL

///|
const MS_NOEXEC = 8UL

///|
const MS_NOATIME = 1024UL

///|
const EACCES = 13

///|
const EROFS = 30

///|
/// Only ext4 may retry read-only. Preserve all restrictions on that attempt.
fn FileSystem::mount(self : FileSystem, attempt : (UInt64) -> Int32) -> Int32 {
  let flags = match self {
    LiveState => MS_NOSUID | MS_NODEV | MS_NOEXEC
    Devtmpfs | Proc | Sysfs => MS_NOSUID
    SquashFS(_) => MS_RDONLY | MS_NOSUID | MS_NODEV | MS_NOEXEC
    Ext4(_, restricted=false) => 0UL
    Ext4(_, restricted=true) => MS_NOSUID | MS_NODEV | MS_NOEXEC | MS_NOATIME
  }
  let err = attempt(flags)
  if self is Ext4(_, ..) && err is (EROFS | EACCES) {
    attempt(flags | MS_RDONLY)
  } else {
    err
  }
}

///|
fn FileSystem::names(self : FileSystem) -> (String, String) {
  match self {
    Devtmpfs => ("devtmpfs", "devtmpfs")
    LiveState => ("openlepus-live", "tmpfs")
    Proc => ("proc", "proc")
    Sysfs => ("sysfs", "sysfs")
    SquashFS(source) => (source, "squashfs")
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
      LiveState => live_flags(flags)
      SquashFS(_) =>
        flags.contains("ro") &&
        flags.contains("nosuid") &&
        flags.contains("nodev") &&
        flags.contains("noexec")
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
  let device = @utf8.encode(source + "\u0000")
  let path = @utf8.encode(target + "\u0000")
  let fs = @utf8.encode(kind + "\u0000")
  let data = if self is LiveState {
    Some(b"mode=0700,size=32m\x00")
  } else {
    None
  }
  let err = self.mount(flags => {
    if mount_raw(device, path, fs, flags, data) == 0 {
      0
    } else {
      last_errno()
    }
  })
  guard err == 0 else { fail("mount \{target} errno=\{err}") }
}

///|
fn live_flags(flags : Array[StringView]) -> Bool {
  ["rw", "nosuid", "nodev", "noexec"].all(flag => flags.contains(flag[:]))
}
