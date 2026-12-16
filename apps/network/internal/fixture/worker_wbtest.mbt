///|
test "fixture progress names fit in comm without truncation" {
  assert_eq(progress(Dhcp, 0U), "dhcp-0")
  assert_eq(progress(Dns, 0U), "dns-0")
  assert_eq(progress(Dhcp, 0xffffffffU), "dhcp-4294967295")
  assert_eq(progress(Dns, 0xffffffffU), "dns-4294967295")
  for role in [@roles.Network, Manager] {
    try progress(role, 0U) catch {
      _ => ()
    } noraise {
      _ => fail("non-fixture role accepted")
    }
  }
}

///|
async test "a fixture publishes bounded progress on its own main thread" {
  let previous = @fs.read_text("/proc/self/comm").trim().to_owned()
  defer ignore(set_name(@utf8.encode(previous + "\u0000")))
  @async.with_timeout(4000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(no_wait=true, () => run(@roles.Family.spec(Dhcp)))
      for ;; {
        let name = @fs.read_text("/proc/self/comm").trim()
        if name.has_prefix("dhcp-") && name != "dhcp-0" {
          break
        }
        @async.sleep(20)
      }
    })
  })
}
