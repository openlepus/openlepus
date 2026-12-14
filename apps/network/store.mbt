///|
/// Only the network owner reads or replaces these confirmed records.
priv struct Store[T] {
  root : String
  name : String
  permission : Int32
  encode : (T) -> String
  decode : (String) -> T raise
}

///|
let wired_store : Store[@model.Settings] = {
  root: "/state",
  name: "settings",
  permission: 0o644,
  encode: @model.Settings::encode,
  decode: @model.Settings::decode,
}

///|
let wireless_store : Store[@model.WirelessSettings] = {
  root: "/state",
  name: "wireless",
  permission: 0o600,
  encode: @model.WirelessSettings::encode,
  decode: @model.WirelessSettings::decode,
}

///|
fn[T] Store::path(self : Store[T]) -> String {
  self.root + "/" + self.name
}

///|
async fn[T] Store::read(self : Store[T]) -> T? {
  guard @fs.exists(self.path()) else { return None }
  Some((self.decode)(@fs.read_text(self.path())))
}

///|
async fn[T] Store::reset(self : Store[T]) -> Unit {
  @fs.remove(self.path() + ".tmp", allow_missing=true)
  @fs.remove(self.path(), allow_missing=true)
}

///|
/// Before rename, any failure leaves the trial eligible for reconfirmation or
/// expiry. After rename, retry only the directory flush to avoid rolling back
/// to a value that no longer matches the file.
async fn[T] Store::save(self : Store[T], value : T) -> Bool {
  let tmp = self.path() + ".tmp"
  let directory = @fs.open(self.root, mode=ReadOnly) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return false
  }
  defer directory.close()
  try {
    @fs.remove(tmp, allow_missing=true)
    @fs.write_text(
      tmp,
      (self.encode)(value),
      permission=self.permission,
      create_mode=CreateNew,
      sync=Full,
    )
    @fs.rename(tmp, self.path())
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => {
      @fs.remove(tmp, allow_missing=true) catch {
        _ => ()
      }
      return false
    }
  }
  @async.retry(ExponentialDelay(initial=500, factor=2.0, maximum=30000), () => {
    directory.sync()
  })
  true
}

///|
async test "failed writes preserve the confirmed record and allow a later save" {
  @async.with_timeout(3000, () => {
    let root = @fs.tmpdir(prefix="openlepus-store")
    defer @fs.remove(root, recursive=true)
    let store = { ..wired_store, root, }
    let good = @model.Settings::initial()
    assert_eq(store.read(), None)
    assert_true(store.save(good))
    let next = { ..good, allow_http: false, }
    let temp = store.path() + ".tmp"
    @fs.mkdir(temp)
    @fs.write_text(temp + "/occupied", "test")
    assert_false(store.save(next))
    assert_eq(store.read(), Some(good))
    @fs.remove(temp, recursive=true)
    assert_true(store.save(next))
    assert_eq(store.read(), Some(next))
    @fs.write_text(temp, "interrupted")
    store.reset()
    assert_eq(store.read(), None)
    assert_false(@fs.exists(temp))
  })
}
