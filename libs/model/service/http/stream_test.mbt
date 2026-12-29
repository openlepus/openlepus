///|
test "both reservations need room on the connection and in the worker" {
  for
    (pool, link_cap, worker_cap) in [
      (@http.StreamPool::Calls, 16, 32),
      (@http.StreamPool::Observers, 10, 20),
    ] {
    for total in 0..<=worker_cap {
      for here in 0..<=link_cap {
        if here <= total {
          assert_eq(
            pool.permits(here, total),
            here < link_cap && total < worker_cap,
          )
        }
      }
    }
  }
}

///|
test "any rejection in a codec turn prevents a subsequent upload or small call" {
  for mask in 0..<256 {
    let mut input = @http.Input::Receiving
    assert_eq(input.transfer(6, 6, 6, upload=true), Send(5))
    assert_eq(input.transfer(6, 6, 1, upload=true), Wait)
    assert_eq(input.transfer(6, 6, 6, upload=false), Wait)
    for i in 0..<8 {
      input = input.finish(reject=(mask & (1 << i)) != 0)
      let refused = (mask & ((1 << (i + 1)) - 1)) != 0
      for upload in [true, false] {
        assert_eq(
          input.transfer(6, 6, 1, upload~),
          if refused {
            Abort
          } else {
            Send(1)
          },
        )
        assert_eq(
          input.transfer(6, 6, 0, upload~),
          if refused {
            Abort
          } else {
            Complete
          },
        )
        assert_eq(input.transfer(6, 5, 1, upload~), Abort)
      }
    }
  }
}

///|
test "gzip selection honors explicit exclusions before wildcards" {
  for header in ["gzip", "br, GZip; q=0.5", "*;q=1.0"] {
    assert_true(@http.accepts_gzip(header))
  }
  for header in ["", "identity", "gzip;q=0.000, *", "*, gzip;q=0", "gzip;q=2"] {
    assert_false(@http.accepts_gzip(header))
  }
}
