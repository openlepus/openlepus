///|
pub async fn Console::dispatch(
  vm : Console,
  op : String,
  rest : ArrayView[String],
) -> String {
  match (op, rest) {
    ("lease", []) => vm.lease()
    ("renew", [dns, .. limit]) if limit.length() <= 1 => {
      let last = if limit is [endpoint] {
        @string.parse_int(endpoint)
      } else {
        150
      }
      guard last is (100..<=254) else { fail("invalid client pool endpoint") }
      vm.send("renew-lan")
      ignore(vm.until("^init: renew-lan$"))
      let lease = vm.lease(last~)
      if dns == "true" {
        assert_eq(vm.until("^dns tcp wired "), "dns tcp wired ready")
      }
      assert_true(vm.until("^relay ") is ("relay ready" | "relay retained"))
      lease
    }
    ("command", [name]) => vm.command(name)
    ("send", [command]) => {
      vm.send(command)
      ""
    }
    ("starts", []) => {
      vm.milestones(["init: started", "OpenLepus Router  manager ready"])
      ""
    }
    ("expect" | "live", [text, ms]) => {
      if op == "live" {
        while vm.lines.try_get() is Some(_) {
          ()
        }
      }
      vm.until(text, timeout=@string.parse_int(ms))
    }
    _ => fail("invalid console request")
  }
}
