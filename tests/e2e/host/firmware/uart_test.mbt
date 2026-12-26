///|
// Reject duplicates immediately. Check parents once all six roles are present.
fn services_ready(output : String) -> Bool raise {
  let roles : Map[String, (Int32, Int32)] = Map([])
  let ids = []
  for line in output.split("\n") {
    let cols = line.trim().split("\t").to_array()
    let role = cols.last().unwrap().to_owned()
    if cols.length() >= 4 &&
      role is ("manager" | "network" | "dhcpd" | "ntpd" | "httpd" | "dnsd") {
      let pid = @string.parse_int(cols[0])
      assert_false(roles.contains(role) || ids.contains(pid))
      roles[role] = (pid, @string.parse_int(cols[1]))
      ids.push(pid)
    }
  }
  if roles.length() == 6 {
    for name, entry in roles {
      assert_eq(
        entry.1,
        if name is ("network" | "manager") {
          1
        } else {
          roles["network"].0
        },
      )
    }
    return true
  }
  false
}

///|
test "UART process inventory distinguishes startup from incorrect ownership" {
  let partial = "2\t1\tx\tmanager\n3\t1\tx\tnetwork\n4\t3\tx\tdhcpd\n5\t3\tx\tntpd\n6\t3\tx\thttpd\n"
  assert_false(services_ready(partial))
  assert_true(services_ready(partial + "7\t3\tx\tdnsd\n"))
  for
    row in ["7\t1\tx\tdnsd", "7\t3\tx\tdhcpd", "6\t3\tx\tdnsd", "x\t3\tx\tdnsd"] {
    let rejected = try {
      ignore(services_ready(partial + row))
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
async test "installed UART wakes on split markers and keeps trailing data" {
  let uart = Uart::new()
  @async.with_timeout(1000, () => {
    @async.with_task_group(group => {
      group.spawn_bg(() => {
        uart.append("le")
        uart.append("pus> ready")
      })
      assert_eq(uart.expect("lepus> "), "lepus> ")
      assert_eq(uart.expect("ready"), "ready")
    })
  })
}

///|
async test "installed UART retains an early prompt across routing readiness" {
  let uart : Uart = Uart::new()
  uart.append("Press Enter to open the demo ")
  uart.append("shell\r\nrouting ready\r\ntrial windows wired=30\r\n")
  assert_eq(
    uart.expect("Press Enter to open the demo shell"),
    "Press Enter to open the demo shell",
  )
  uart.append("lepus> ")
  assert_eq(
    uart.expect("lepus> "),
    "\r\nrouting ready\r\ntrial windows wired=30\r\nlepus> ",
  )
}
