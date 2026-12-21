///|
/// The root listener is confined to the test's private tmpfs /run.
async test "isolated restart client retries a lost result with the same request" {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard @roles.ControlListener::open() is Some(listener) else {
    fail("control listener unavailable")
  }
  defer listener.close()
  let original : Ref[@service.RestartRequest?] = Ref(None)
  let count = Ref(0)
  @async.with_timeout(5000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          guard listener.accept() is Some(peer) else {
            @async.sleep(5)
            continue
          }
          let packet = @async.with_timeout(1000, () => {
            for ;; {
              match peer.receive() {
                ControlIdle => @async.sleep(5)
                ControlPacket(value) => return value
                _ => fail("missing client packet")
              }
            }
            b""
          })
          if packet == b"snapshot" {
            let snapshot : @service.RestartSnapshot = {
              owner: "owner-1",
              lan_dhcp: Some(7UL),
              lan_dns: None,
              https: Some(2UL),
              ntp: None,
            }
            assert_true(peer.send(@utf8.encode(snapshot.encode())))
          } else {
            let text = @utf8.decode(packet[:])
            assert_eq(text.has_prefix("result "), original.val is Some(_))
            let request = @service.RestartRequest::decode(
              if original.val is Some(_) {
                text[7:].to_owned()
              } else {
                text
              },
            )
            assert_true(request.target is LanDhcp)
            assert_eq(request.owner, "owner-1")
            assert_eq(request.epoch, 7UL)
            if original.val is Some(previous) {
              assert_eq(request, previous)
              assert_true(peer.send(b"succeeded"))
            } else {
              original.val = Some(request)
            }
            count.val += 1
          }
          peer.close()
        }
      })
      assert_eq(restart(LanDhcp), Result(Finished(RestartSucceeded)))
      assert_eq(count.val, 2)
    })
  })
}

///|
/// The supervisor endpoint is in a disposable /run in a private namespace.
/// A lost response and a new client instance must retain the operation ID.
async test "isolated supervisor client recovers the same result after reconnect" {
  if @env.get_env_var("OPENLEPUS_CONTROL_ISOLATED") != Some("1") {
    return
  }
  guard @roles.ControlListener::open_for(SupervisorControl) is Some(listener) &&
    @service.RestartGate::new("boot-1") is Some(gate) else {
    fail("supervisor control unavailable")
  }
  defer listener.close()
  let requests = Ref(0)
  let transitions = Ref(0)
  @async.with_timeout(6000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => {
        for ;; {
          guard listener.accept() is Some(peer) else {
            @async.sleep(5)
            continue
          }
          let packet = @async.with_timeout(1000, () => {
            for ;; {
              match peer.receive() {
                ControlIdle => @async.sleep(5)
                ControlPacket(value) => return value
                _ => fail("missing supervisor packet")
              }
            }
            b""
          })
          if packet == b"snapshot" {
            let snapshot : @service.SupervisorRestartSnapshot = {
              owner: "boot-1",
              manager: Some(1UL),
              network: Some(1UL),
            }
            assert_true(peer.send(@utf8.encode(snapshot.encode())))
          } else {
            let text = @utf8.decode(packet[:])
            let query = text.has_prefix("result ")
            assert_eq(query, requests.val > 0)
            let request = @service.SupervisorRestartIntent::decode(
              if query {
                text[7:].to_owned()
              } else {
                text
              },
            ).request()
            assert_eq(request.operation, "same-operation")
            assert_true(request.target is Manager)
            let answer = gate.admit(request, epoch=1UL, available=!query)
            requests.val += 1
            match answer {
              Accepted => transitions.val += 1 // lose first result
              Pending => {
                assert_true(gate.finish(request, RestartSucceeded))
                assert_true(peer.send(b"pending"))
              }
              Finished(RestartSucceeded) => assert_true(peer.send(b"succeeded"))
              _ => fail("unexpected supervisor admission")
            }
          }
          peer.close()
        }
      })
      guard observe_supervisor() is Some(snapshot) else {
        fail("missing snapshot")
      }
      assert_eq(snapshot.owner, "boot-1")
      let intent : @service.SupervisorRestartIntent = {
        owner: snapshot.owner,
        operation: "same-operation",
        target: Manager,
        epoch: 1UL,
      }
      assert_eq(supervisor_request(intent, query=false), Unknown)
      assert_eq(wait_supervised(intent), Result(Finished(RestartSucceeded)))
      // A new manager only reads the result.
      assert_eq(
        supervisor_request(intent, query=true),
        Result(Finished(RestartSucceeded)),
      )
      assert_eq(requests.val, 4)
      assert_eq(transitions.val, 1)
    })
  })
}
