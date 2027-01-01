///|
/// Hold the verified mount open for the entire writer lifetime. Resolving
/// children through this descriptor never falls through to an uncovered
/// /state directory if the mount disappears. The worker launches no children.
#borrow(fd)
extern "C" fn duplicate(fd : @types.Fd) -> Int32 = "dup"

///|
priv struct Volume {
  owner : Authority
  root : String
  boot : Bytes
  writable : Bool
}

///|
fn boot_id(text : String) -> Bytes raise {
  let value = text.trim().to_owned()
  guard value.split("-").to_array() is [a, b, c, d, e] &&
    a.length() == 8 &&
    b.length() == 4 &&
    c.length() == 4 &&
    d.length() == 4 &&
    e.length() == 12 else {
    fail("invalid boot ID")
  }
  let bytes = @hex.decode(value.replace_all(old="-", new=""))
  guard valid_boot(bytes) else { fail("invalid boot ID") }
  bytes
}

///|
async fn state_volume(owner : Authority) -> (Volume, Int32) {
  let directory = @fs.open("/state", mode=ReadOnly)
  defer directory.close()
  let fd = duplicate(directory.fd())
  guard fd >= 0 else { fail("cannot pin state volume") }
  errdefer ignore(@linux.close_fd(fd))
  let writable = @linux.state_writable(
    @fs.read_text("/proc/self/fdinfo/\{fd}"),
    @fs.read_text("/proc/self/mountinfo"),
    live=@fs.exists("/etc/live"),
  )
  let boot = boot_id(@fs.read_text("/proc/sys/kernel/random/boot_id"))
  ({ owner, root: "/proc/self/fd/\{fd}", boot, writable, }, fd)
}

///|
fn archive_name(owner : Authority) -> String {
  owner.archive + ".v1"
}

///|
/// Outside the archive namespace, since no lease can have been granted
/// before the first archive and marker are both durable.
fn initial_stage(owner : Authority) -> String {
  "." + archive_name(owner) + ".init"
}

///|
/// Only the boot-time reset owner removes these files, before any
/// authoritative worker starts. Never use a prefix glob on persistent data.
pub fn reset_files() -> Array[String] {
  let files = []
  for owner in [lan, radio] {
    let archive = archive_name(owner)
    files.push(initial_stage(owner))
    files.push(archive + ".tmp")
    files.push(archive)
    files.push(archive + ".initialized")
  }
  files
}

///|
fn Volume::archive(self : Volume) -> String {
  archive_name(self.owner)
}

///|
fn Volume::marker(self : Volume) -> String {
  self.archive() + ".initialized"
}

///|
async fn read_binary(path : String, limit : Int32) -> Bytes {
  guard @fs.kind(path, follow_symlink=false) == Regular else {
    fail("expected regular DHCP file")
  }
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard size > 0L && size <= limit.to_int64() else {
    fail("invalid DHCP file length")
  }
  file.read_exactly(size.to_int())
}

///|
async fn write_new(path : String, data : Bytes) -> Unit {
  let file = @fs.open(
    path,
    mode=WriteOnly,
    create_mode=CreateNew,
    permission=0o600,
  )
  defer file.close()
  file.write(data)
  file.sync()
}

///|
async fn Volume::sync(self : Volume) -> Unit {
  let dir = @fs.open(self.root, mode=ReadOnly)
  defer dir.close()
  dir.sync()
}

///|
/// The exclusive worker can reuse the same scratch name for both records.
/// Only publish complete files, and sync the archive before the marker.
async fn Volume::install(
  self : Volume,
  name : String,
  contents : Bytes,
  initial~ : Bool,
) -> Unit {
  guard self.writable else { fail("read-only DHCP volume") }
  let path = self.root + "/" + name
  let stage = if initial {
    self.root + "/" + initial_stage(self.owner)
  } else {
    path + ".tmp"
  }
  @fs.remove(stage, allow_missing=true)
  write_new(stage, contents)
  @fs.rename(stage, path, replace=name != self.marker())
  self.sync()
}

///|
/// Exactly one authoritative record. A previous copy cannot safely answer
/// after a later binding, so no backup is ever read, even on failure.
async fn Volume::commit(
  self : Volume,
  snapshot : @dhcp.Snapshot,
  now : UInt64,
  initial~ : Bool = false,
) -> Unit {
  self.install(
    self.archive(),
    self.owner.encode_archive(snapshot, self.boot, now),
    initial~,
  )
}

///|
priv enum Recovery {
  Loading
  Ready(@dhcp.Engine)
  ReadOnly(@dhcp.Engine)
  Invalid
  Failed
}

///|
/// An initialized disk must have a valid archive, even if the last lease
/// expired. Ignore an interrupted stage when the primary is intact.
async fn Volume::load(
  self : Volume,
  pool : @dhcp.Pool,
  now : UInt64,
  reservations : Array[@dhcp.Reservation],
) -> (@dhcp.Engine, Bool, Bool) {
  let files = @fs.readdir(self.root)
  let initialized = files.contains(self.marker())
  if initialized {
    let expected = self.owner.magic
    guard read_binary(self.root + "/" + self.marker(), expected.length()) ==
      expected else {
      fail("invalid DHCP marker")
    }
  }
  let (store, refresh) = if files.contains(self.archive()) {
    let data = read_binary(
      self.root + "/" + self.archive(),
      self.owner.max_archive(),
    )
    // Only first initialization can leave an empty archive without its
    // marker. No binding can be acknowledged until both are durable.
    guard initialized || data.length() == @dhcp_worker.EMPTY_ARCHIVE else {
      fail("missing DHCP marker")
    }
    self.owner.decode_archive(data, self.boot, now)
  } else {
    guard !files.any(name => name.has_prefix(self.owner.archive + ".")) else {
      fail("missing DHCP archive")
    }
    (self.owner.store(), true)
  }
  guard @dhcp.Engine::start(store, pool, now, reservations~) is Some(engine) else {
    fail("incompatible DHCP state")
  }
  (engine, refresh, initialized)
}

///|
/// Rebase once per boot and retire rows that expired while stopped.
/// A read-only volume can still supply the table for management checks.
async fn Volume::recover(
  self : Volume,
  pool : @dhcp.Pool,
  now : UInt64,
  reservations~ : Array[@dhcp.Reservation] = [],
) -> Recovery {
  let (engine, refresh, initialized) = self.load(pool, now, reservations) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return Invalid
  }
  if !self.writable {
    return ReadOnly(engine)
  }
  try {
    if refresh {
      self.commit(engine.snapshot().unwrap(), now, initial=!initialized)
    } else {
      // A previous owner may have died between rename and directory sync.
      self.sync()
    }
    if !initialized {
      self.install(self.marker(), self.owner.magic, initial=true)
    }
  } catch {
    err => {
      engine.stop()
      if @async.is_being_cancelled() {
        raise err
      }
      return Failed
    }
  }
  Ready(engine)
}
