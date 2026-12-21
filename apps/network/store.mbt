///|
/// The test driver can stop an operation on disposable lab media. The direct
/// device board has no driver and never reads the lab's control file.
#derive(Eq)
priv enum StoreStep {
  Backup
  Write
  Rename
  Sync
  Cleanup
  Restore
}

///|
/// Only the network owner reads or replaces these confirmed records.
priv struct Store[T] {
  kind : @model.NetworkKind
  root : String
  name : String
  permission : Int32
  encode : (T) -> String
  decode : (String) -> T raise
  inject : (async (StoreStep) -> Unit)?
}

///|
let wired_store : Store[@model.Settings] = {
  kind: Wired,
  root: "/state",
  name: "settings",
  permission: 0o644,
  encode: @model.Settings::encode,
  decode: text => {
    let value = @model.Settings::decode(text)
    guard value.problem() is None else { fail("invalid wired record") }
    value
  },
  inject: None,
}

///|
let wireless_store : Store[@model.WirelessSettings] = {
  kind: Wireless,
  root: "/state",
  name: "wireless",
  permission: 0o600,
  encode: @model.WirelessSettings::encode,
  decode: text => {
    let value = @model.WirelessSettings::decode(text)
    guard value.problem() is None && value.password != "" else {
      fail("invalid wireless record")
    }
    value
  },
  inject: None,
}

///|
fn[T] Store::path(self : Store[T]) -> String {
  self.root + "/" + self.name
}

///|
async fn[T] Store::check(self : Store[T], step : StoreStep) -> Unit {
  if self.inject is Some(inject) {
    inject(step)
  }
}

///|
/// A surviving .prev always wins, even if the candidate is readable.
/// Select it without requiring writable media. The loop repairs the primary
/// after activation, leaving management available on a read-only filesystem.
async fn[T] Store::read(
  self : Store[T],
  entries? : Array[String],
) -> (T?, Bool) {
  let files = match entries {
    Some(files) => files
    None => @fs.readdir(self.root)
  }
  let previous = files.contains(self.name + ".prev")
  let record = @service.recovery_record(
    previous~,
    primary=!previous && files.contains(self.name),
  )
  let path = match record {
    Missing => return (None, false)
    Previous => self.path() + ".prev"
    Primary => self.path()
  }
  (Some((self.decode)(@fs.read_text(path))), record is Previous)
}

///|
async fn[T] Store::reset(self : Store[T]) -> Unit {
  for suffix in [".tmp", ".prev", ".setup", ""] {
    @fs.remove(self.path() + suffix, allow_missing=true)
  }
}

///|
async fn[T] Store::sync(self : Store[T]) -> Unit {
  let directory = @fs.open(self.root, mode=ReadOnly)
  defer directory.close()
  directory.sync()
}

///|
async fn[T] Store::stage(self : Store[T], value : T) -> Unit {
  let tmp = self.path() + ".tmp"
  @fs.remove(tmp, allow_missing=true)
  @fs.write_text(
    tmp,
    (self.encode)(value),
    permission=self.permission,
    create_mode=CreateNew,
    sync=Full,
  )
}

///|
/// Sync both directory changes. Failure of the second flush still leaves
/// the save unresolved. Repeating this step never replaces a candidate.
async fn[T] Store::finish(self : Store[T], setup~ : Bool = false) -> Unit {
  self.check(Sync)
  self.sync()
  @fs.remove(self.path() + ".prev", allow_missing=true)
  if setup {
    @fs.remove(self.path() + ".setup", allow_missing=true)
  }
  self.check(Cleanup)
  self.sync()
}

///|
/// Even the first trial has a confirmed value (the boot defaults). Persist
/// that value and its name before changing the primary. A failed replacement
/// can be retried before the original deadline. After replacement retry finish
/// only, regardless of how much time that takes.
async fn[T] Store::save(
  self : Store[T],
  candidate : T,
  saved : T,
  setup~ : Bool = false,
) -> @model.StorageState {
  let path = self.path()
  let tmp = path + ".tmp"
  try {
    self.stage(saved)
    // A first backup contains the boot defaults. If a repair later copies
    // those defaults to the primary, it must not complete setup. Keep the
    // marker until a confirmed save retires the backup in the same flush.
    if setup {
      @fs.write_text(path + ".setup", "", permission=0o600)
    }
    @fs.rename(tmp, path + ".prev")
    self.check(Backup)
    self.sync()
    self.check(Write)
    self.stage(candidate)
    self.check(Rename)
    @fs.rename(tmp, path)
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => {
      @fs.remove(tmp, allow_missing=true) catch {
        _ => ()
      }
      return WriteFailed
    }
  }
  self.finish(setup~) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return SyncPending
  }
  Ready
}

///|
/// Copy instead of moving the only known-good record. A second interruption
/// is handled by the same startup rule as the first.
async fn[T] Store::recover(self : Store[T], saved : T) -> Unit {
  self.check(Restore)
  self.stage(saved)
  @fs.rename(self.path() + ".tmp", self.path())
  self.finish()
}
