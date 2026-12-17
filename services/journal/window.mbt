///|
const ROOT = "/run/journal"

///|
/// PID 1 supplies the same anonymous session to every Linux router process.
/// Losing the publication directory does not change this identity.
const SESSION = "OPENLEPUS_BOOT_SESSION"

///|
/// One live file and at most one staged replacement per writer. Bound reads
/// before allocating or decoding, including when a local file is corrupt.
const MAX_BYTES = 12288

///|
fn name(writer : @model.JournalWriter) -> String {
  match writer {
    Network => "network"
    Manager => "manager"
  }
}

///|
fn path(root : String, writer : @model.JournalWriter) -> String {
  root + "/" + name(writer)
}

///|
async fn uuid() -> String {
  let id = @fs.read_text("/proc/sys/kernel/random/uuid").trim().to_owned()
  guard @model.journal_id_valid(id) else { fail("missing journal identity") }
  id
}

///|
async fn check_directory(root : String) -> Unit {
  guard @fs.kind(root, follow_symlink=false) == Directory else {
    fail("invalid journal directory")
  }
}

///|
fn encode(window : @model.JournalWindow) -> Bytes raise {
  let bytes = @utf8.encode(@json.to_json(window).stringify())
  guard bytes.length() <= MAX_BYTES else { fail("journal too large") }
  bytes
}

///|
/// Hold an advisory lock on the published inode. A reader can distinguish
/// a stopped producer without storing its PID or writing an idle heartbeat.
async fn publish(root : String, window : @model.JournalWindow) -> @fs.File {
  let body = encode(window)
  check_directory(root)
  let dir = @fs.opendir(root)
  defer dir.close()
  let tmp = name(window.writer) + ".tmp"
  dir.remove(tmp, allow_missing=true)
  errdefer (dir.remove(tmp, allow_missing=true) catch { _ => () })
  let file = dir.open(
    tmp,
    mode=WriteOnly,
    create_mode=CreateNew,
    permission=0o600,
  )
  errdefer file.close()
  guard file.try_lock(Exclusive) else { fail("unavailable journal") }
  file.write(body)
  check_directory(root)
  @fs.rename(root + "/" + tmp, path(root, window.writer))
  file
}

///|
async fn Writer::serve_at(
  self : Writer,
  root : String,
  boot : String?,
  check_ms~ : Int32 = 5000,
) -> Unit {
  guard boot is Some(boot) && @model.journal_id_valid(boot) else {
    self.failures = self.failures.min(2147483646) + 1
    return
  }
  let mut generation = None
  let mut current : @fs.File? = None
  let mut retry_ms = 500
  defer (if current is Some(file) { file.close() })
  for ;; {
    // Only metadata is read on idle checks. A lost directory or window
    // can be restored from this process's ring without another event.
    let changed = current is None ||
      @async.with_timeout_opt(check_ms, () => self.pending.get()) is Some(_)
    let file = @async.with_timeout(1000, () => {
      let target = path(root, self.writer)
      if current is None || !@fs.exists(target) {
        @fs.mkdir(root, permission=0o700, allow_existing=true)
        check_directory(root)
        @fs.chmod(root, 0o700)
      } else if !changed {
        check_directory(root)
        if @fs.kind(target, follow_symlink=false) == Regular {
          return None
        }
      }
      if generation is None {
        generation = Some(uuid())
      }
      let uptime = @metrics.uptime_seconds()
      // Include everything received during setup, retaining at most one
      // replacement hint for events that arrive after the snapshot.
      ignore(self.pending.try_get())
      let window = self.snapshot(boot, generation.unwrap(), uptime, seconds())
      Some(publish(root, window))
    }) catch {
      err if @async.is_being_cancelled() => raise err
      _ => {
        self.failures = self.failures.min(2147483646) + 1
        // A failed replacement leaves the last complete window available,
        // but it must no longer look current to a new reader.
        if current is Some(previous) {
          previous.close()
          current = None
        }
        // A busy producer cannot bypass the backoff. The ring continues to
        // collect facts, and the next attempt rechecks the directory.
        @async.sleep(retry_ms)
        retry_ms = (retry_ms * 2).min(8000)
        continue
      }
    }
    guard file is Some(replacement) else { continue }
    if current is Some(previous) {
      previous.close()
    }
    current = Some(replacement)
    retry_ms = 500
    @async.sleep(100)
  }
}

///|
pub async fn Writer::serve(self : Writer) -> Unit {
  self.serve_at(ROOT, @env.get_env_var(SESSION))
}

///|
async fn read_at(
  root : String,
  writer : @model.JournalWriter,
  boot : String?,
) -> @model.JournalWindow? {
  guard boot is Some(boot) && @model.journal_id_valid(boot) else { return None }
  let source = path(root, writer)
  guard @fs.exists(source) else { return None }
  check_directory(root)
  guard @fs.kind(source, follow_symlink=false) == Regular else {
    fail("invalid journal file")
  }
  let file = @fs.open(source, mode=ReadOnly)
  defer file.close()
  let size = file.size()
  guard file.kind() == Regular && size > 0L && size <= MAX_BYTES.to_int64() else {
    fail("invalid journal size")
  }
  let text = @utf8.decode(file.read_exactly(size.to_int()))
  let window : @model.JournalWindow = @json.from_json(
    @json.parse(text, reject_duplicate_keys=true),
  )
  guard window.valid(writer) && window.boot == boot else {
    fail("invalid journal window")
  }
  Some({ ..window, stale: file.try_lock(Shared), })
}

///|
pub async fn read(writer : @model.JournalWriter) -> @model.JournalWindow? {
  read_at(ROOT, writer, @env.get_env_var(SESSION))
}

///|
/// Register independently of the public network-state watcher. Delivery
/// indicates that a reader should reload the latest window, never a command.
pub async fn watch(
  changed : () -> Unit,
  ready~ : () -> Unit = () => (),
) -> Unit {
  guard @env.get_env_var(SESSION) is Some(boot) && @model.journal_id_valid(boot) else {
    return
  }
  watch_at(ROOT, changed, ready)
}

///|
async fn watch_at(
  root : String,
  changed : () -> Unit,
  ready : () -> Unit,
) -> Unit {
  check_directory(root)
  let watcher = @fs.Watcher(root, ignored_paths=name => {
    name != "network" && name != "manager"
  })
  defer watcher.close()
  ready()
  for ;; {
    watcher.wait_any()
    changed()
  }
}
