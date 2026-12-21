///|
test "request idle limit, absolute header limit and authorized upload" {
  assert_eq(@rescue.request_poll(7999U, 3499U, upload=false, ready=false), Wait)
  assert_eq(
    @rescue.request_poll(7999U, 3500U, upload=false, ready=false),
    Ready,
  )
  assert_eq(@rescue.request_poll(7999U, 0U, upload=false, ready=true), Ready)
  assert_eq(@rescue.request_poll(8000U, 0U, upload=false, ready=true), Expired)
  assert_eq(@rescue.request_poll(119999U, 0U, upload=true, ready=true), Ready)
  assert_eq(@rescue.request_poll(120000U, 0U, upload=true, ready=true), Expired)
}

///|
test "deliver changes immediately and stop retrying after three heartbeats" {
  assert_eq(@rescue.event_poll(0U, pending=true), Ready)
  assert_eq(@rescue.event_poll(4999U, pending=false), Wait)
  assert_eq(@rescue.event_poll(5000U, pending=false), Ready)
  assert_eq(@rescue.event_poll(14999U, pending=true), Ready)
  assert_eq(@rescue.event_poll(15000U, pending=true), Expired)
}

///|
test "expiry wins over a simultaneous wakeup across clock wrap" {
  // Each deadline falls at tick zero. Work is ready on both sides.
  let header = 0U - 8000U
  let upload = 0U - 120000U
  let event = 0U - 15000U
  let frame = 0U - 2000U
  for now in [0xffffffffU, 0U, 1U] {
    let expected : @rescue.Poll = if now == 0xffffffffU {
      Ready
    } else {
      Expired
    }
    assert_eq(
      @rescue.request_poll(now - header, 3500U, upload=false, ready=false),
      expected,
    )
    assert_eq(
      @rescue.request_poll(now - upload, 0U, upload=true, ready=true),
      expected,
    )
    assert_eq(@rescue.event_poll(now - event, pending=true), expected)
    assert_eq(poll(now - frame, 0U, partial=true, complete=true), expected)
  }
}

///|
fn poll(
  age : UInt32,
  idle : UInt32,
  partial~ : Bool = false,
  complete~ : Bool = false,
  pending~ : Bool = false,
  ended~ : Bool = false,
) -> @rescue.Poll {
  @rescue.dns_poll(age, idle, partial~, complete~, pending~, ended~)
}

///|
test "partial DNS frames expire independently of queued queries and replies" {
  assert_eq(poll(0U, 2999U), Wait)
  assert_eq(poll(0U, 3000U), Expired)
  assert_eq(poll(1999U, 3000U, partial=true), Wait)
  assert_eq(poll(2000U, 0U, partial=true, complete=true), Expired)
  assert_eq(poll(1999U, 3000U, partial=true, complete=true), Ready)
  assert_eq(poll(2000U, 3000U, complete=true), Ready)
  assert_eq(poll(0U, 2999U, complete=true, pending=true), Wait)
  assert_eq(poll(0U, 3000U, complete=true, pending=true), Expired)
  assert_eq(poll(0U, 0U, ended=true, pending=true), Wait)
  assert_eq(poll(0U, 0U, ended=true), Ready)
  assert_eq(poll(0U, 3000U, ended=true), Expired)
  assert_eq(poll(1999U, 3000U, partial=true, ended=true), Ready)
  assert_eq(poll(1999U, 3000U, partial=true, pending=true), Expired)
}

///|
test "a partial tail keeps its original deadline across the millisecond counter wrap" {
  // The first byte arrived one second before the 32-bit clock wrapped.
  // Acknowledging the previous reply frees the writer without resetting age.
  let first = 0xfffffc18U
  assert_eq(
    poll(998U - first, 2999U, partial=true, complete=true, pending=true),
    Wait,
  )
  assert_eq(poll(999U - first, 0U, partial=true, complete=true), Ready)
  assert_eq(poll(1000U - first, 1U, partial=true), Expired)
}
