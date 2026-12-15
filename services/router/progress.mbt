///|
/// The main loop checkpoints on either side of the wired checks. The longest
/// single step is an 8 s address change plus the 400 ms response drain. Radio
/// work runs in a separate task. A wedged step cannot renew its own evidence.
const CONTROL_TIMEOUT_SECONDS = 10UL

///|
#derive(Eq, ToJson, FromJson)
priv struct Owner {
  pid : Int32
  started : UInt64
}

///|
#derive(ToJson, FromJson)
priv struct Progress {
  owner : Owner
  at : UInt64
}

///|
/// Linux stat fields 1 and 22 identify a process across PID reuse. The
/// parenthesized name may itself contain spaces and closing parentheses.
fn owner_of(stat : String) -> Owner? {
  guard stat.before(" (") is Some(number) &&
    stat.rev_split_once(") ") is Some((_, tail)) else {
    return None
  }
  let fields = tail.split(" ").to_array()
  guard fields.length() >= 20 && fields[0] != "Z" && fields[0] != "X" else {
    return None
  }
  let pid = @string.parse_int(number, radix=10) catch { _ => return None }
  guard pid > 1 else { return None }
  let started = @string.parse_uint64(fields[19], radix=10) catch {
    _ => return None
  }
  Some({ pid, started, })
}

///|
fn Progress::state(
  self : Progress,
  owner : Owner?,
  now : UInt64,
) -> @model.ControllerState? {
  guard self.at <= now else { return None }
  if owner != Some(self.owner) || now - self.at >= CONTROL_TIMEOUT_SECONDS {
    Some(Stale)
  } else {
    Some(Current)
  }
}

///|
async fn State::checkpoint(self : State, now : UInt64) -> Unit {
  let key = now.to_string()
  guard self.previous.get(Progress) != Some(key) else { return }
  guard owner_of(@fs.read_text("/proc/self/stat")) is Some(owner) else {
    return
  }
  let progress : Progress = { owner, at: now, }
  replace(
    self.path(Progress),
    @json.ToJson::to_json(progress).stringify(),
    permission=0o600,
  )
  self.previous[Progress] = key
}

///|
/// Called only by the owner's control loop. Never let a failed observation
/// interrupt forwarding, confirmation or rollback. A lost record expires.
pub async fn checkpoint() -> Unit {
  live.checkpoint(@metrics.uptime_seconds()) catch {
    err if @async.is_being_cancelled() => raise err
    _ => ()
  }
}

///|
/// Keep process identity private. A missing or unreadable stamp does not
/// invalidate the rest of a network reading. The write gate reads it anew.
async fn State::controller(self : State) -> @model.ControllerState? {
  try {
    let progress : Progress = @json.from_json(
      @json.parse(
        @fs.read_text(self.path(Progress)),
        reject_duplicate_keys=true,
      ),
    )
    guard progress.owner.pid > 1 else { return None }
    let owner = owner_of(@fs.read_text("/proc/\{progress.owner.pid}/stat")) catch {
      err if @async.is_being_cancelled() => raise err
      _ => None
    }
    progress.state(owner, @metrics.uptime_seconds())
  } catch {
    err if @async.is_being_cancelled() => raise err
    _ => None
  }
}
