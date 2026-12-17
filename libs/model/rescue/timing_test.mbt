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
  assert_eq(@rescue.event_poll(15000U, pending=false), Expired)
}
