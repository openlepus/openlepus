///|
extern "C" fn start() -> Int32 = "web_listen"

///|
extern "C" fn stop() -> Unit = "web_stop"

///|
extern "C" fn accept() -> Int32 = "web_accept"

///|
extern "C" fn dial() -> Int32 = "web_connect"

///|
fn descriptor(value : Int32) -> @types.Fd = "%identity"

///|
#borrow(address)
extern "C" fn register(address : Bytes) -> Int32 = "web_register"

///|
extern "C" fn close_fd(fd : Int32) -> Int32 = "close"

///|
pub fn unregister(fd : Int32) -> Unit {
  ignore(close_fd(fd))
}

///|
/// Linux publishes a bounded lock record. FreeBSD observes the interface.
/// Compare the exact bytes without accepting a prefix of an oversized record.
fn same_binding(expected : Bytes, observed : Bytes) -> Bool {
  observed.length() <= 15 && expected == observed
}

///|
pub fn publish(address : String) -> Int32 raise {
  let fd = register(@utf8.encode(address) + b"\x00")
  guard fd >= 0 else { fail("cannot publish HTTPS worker") }
  fd
}

///|
pub fn check(stream : @raw_fd.RawFdStream, address : String) -> Unit raise {
  guard current(number(stream.fd()), @utf8.encode(address)) else {
    fail("inactive HTTPS worker")
  }
}

///|
pub async fn connect() -> @raw_fd.RawFdStream {
  let fd = dial()
  guard fd >= 0 else { fail("manager unavailable") }
  @raw_fd.RawFdStream(descriptor(fd))
}

///|
pub async fn serve(
  handle : async (@raw_fd.RawFdStream) -> Unit,
  ready~ : async () -> Unit = () => (),
) -> Unit {
  let fd = start()
  guard fd >= 0 else { fail("cannot start management socket") }
  defer stop()
  let wake = @raw_fd.RawFd(descriptor(fd))
  defer wake.close()
  let signal = FixedArray::make(128, b'\x00')
  let slots = @async.Semaphore(64)
  println("OpenLepus OS  manager ready")
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, allow_failure=true, ready)
    while true {
      slots.acquire()
      match accept() {
        -1 => {
          slots.release()
          guard wake.read_into_once(signal.mut_view()) == 128 else {
            fail("listener closed")
          }
        }
        -2 => slots.release()
        fd if fd >= 0 =>
          group.spawn_bg(allow_failure=true, () => {
            defer slots.release()
            let stream = @raw_fd.RawFdStream(descriptor(fd))
            defer stream.close()
            handle(stream)
          })
        _ => fail("listener failed")
      }
    }
  })
}

///|
fn number(fd : @types.Fd) -> Int32 = "%identity"
