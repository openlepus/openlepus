///|
async test "LAN listeners overlap a delayed WAN but never precede the input policy" {
  let roots = @async.Semaphore(2, initial_value=0)
  let listeners = @async.Semaphore(2, initial_value=0)
  let forwarded = @async.Semaphore(2, initial_value=0)
  let mut policy = false
  let mut lan = false
  let mut wan = false
  let mut route = false
  let mut dns = false
  let mut https = false
  let mut forwarding = false
  @async.with_timeout(2000, () => {
    start_wired(step => {
      match step {
        WanAddress => {
          roots.release()
          // No timer assumption. The route can progress only if both
          // listeners are allowed to start before the WAN is ready.
          listeners.acquire()
          listeners.acquire()
          wan = true
        }
        LanAddress => {
          lan = true
          roots.release()
        }
        Policy => {
          roots.acquire()
          roots.acquire()
          policy = true
        }
        DefaultRoute => {
          assert_true(wan)
          route = true
        }
        DhcpDns => {
          assert_true(lan && policy)
          listeners.release()
          // Neither listener may finish until both have started. The
          // owner must still wait for them after it enables forwarding.
          forwarded.acquire()
          dns = true
        }
        Https => {
          assert_true(lan && policy)
          listeners.release()
          forwarded.acquire()
          https = true
        }
        Forward => {
          assert_true(lan && policy && route)
          forwarding = true
          forwarded.release()
          forwarded.release()
        }
      }
    })
  })
  assert_true(dns && https && forwarding)
}

///|
async test "a policy failure cancels in-flight work before rollback and blocks listeners" {
  let started = @async.Semaphore(1, initial_value=0)
  let mut stopped = false
  let mut exposed = false
  @async.with_timeout(2000, () => {
    let completed = try {
      start_wired(step => {
        match step {
          WanAddress => {
            defer {
              stopped = true
            }
            started.release()
            @async.Semaphore(1, initial_value=0).acquire()
          }
          LanAddress => ()
          Policy => {
            started.acquire()
            fail("unavailable policy")
          }
          DefaultRoute | DhcpDns | Https | Forward => exposed = true
        }
      })
      true
    } catch {
      err if @async.is_being_cancelled() => raise err
      _ => false
    }
    assert_true(!completed && stopped && !exposed)
  })
}
