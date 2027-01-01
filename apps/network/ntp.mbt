///|
/// Network serializes lease changes and role replacement. Keep intent
/// through a clock worker failure. Only the current child can acknowledge it.
async fn Wired::install_time(self : Wired, child : @process.Process) -> Unit {
  let sources : @router.TimeSources = {
    revision: self.time_revision + 1UL,
    addresses: self.time_sources,
  }
  let expected = sources.installed(child.pid)
  @async.with_timeout(750, () => {
    child.stdin.write(sources.encode())
    guard child.stdout.read_exactly(expected.length()) == expected &&
      Daemon::Ntpd.pid() == Some(child.pid) &&
      child.try_wait() is None else {
      fail("time source readback unavailable")
    }
  })
  self.time_revision = sources.revision
}

///|
fn Wired::close_clock(self : Wired) -> Unit {
  if self.ntp.process is Some(child) {
    child.stdin.close()
    child.stdout.close()
    self.ntp.process = None
  }
  self.time_revision = 0UL
}

///|
/// A partial exchange makes the pipe unusable. Only retire this clock
/// instance. The normal repair loop installs the latest set on its successor.
async fn Wired::set_ntp(self : Wired, sources : Array[String]?) -> Unit {
  self.time_sources = sources.unwrap_or([])
  if @roles.supervised_lan() is Some(fd) {
    self.time_pending = true
    self.publish_time(fd) catch {
      err if @async.is_being_cancelled() => raise err
      _ => ()
    }
    return
  }
  guard self.ntp.process is Some(child) else { return }
  self.install_time(child) catch {
    err => {
      self.close_clock()
      child.cancel()
      if @async.is_being_cancelled() {
        raise err
      }
    }
  }
}

///|
/// A late reply or worker replacement can invalidate the last endpoint
/// token. Inspect before retrying and leave the WAN lease intact on failure.
async fn Wired::publish_time(self : Wired, fd : Int32) -> Unit {
  let desired = self.time_sources
  @async.with_timeout(750, () => {
    self.endpoint(fd, Clock, Inspect)
    guard self.ntp.supervised is Some((pid, token)) &&
      self.time_sources == desired else {
      fail("stale clock publication")
    }
    self.endpoint(fd, Clock, SetTime(token, pid, desired))
    self.time_pending = self.time_sources != desired
  })
}
