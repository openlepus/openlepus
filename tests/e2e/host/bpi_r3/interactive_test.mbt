///|
let rescue_profile = "device-hardware-rescue"

///|
async fn Board::wake(self : Board) -> Unit {
  @async.with_task_group(g => {
    g.spawn_bg(no_wait=true, () => {
      for ;; {
        self.send("")
        @async.sleep(500)
      }
    })
    ignore(self.expect([" # "], timeout=12000))
  })
}

///|
async fn Board::shell(
  self : Board,
  cmd : String,
  expected : Array[String],
  timeout~ : Int32 = 15000,
) -> String {
  self.send("echo BEGIN; " + cmd + "; echo; echo DONE")
  ignore(self.expect(["\nBEGIN\r\n"], timeout~))
  let text = self.expect(["\nDONE\r\n"], timeout~).replace_all(old="\r", new="")
  for i, marker in expected {
    guard text.contains(marker) else {
      fail(self.log.report("missing shell result " + i.to_string(), []))
    }
  }
  text
}

///|
fn fields(line : StringView) -> Array[String] {
  line
  .trim()
  .to_owned()
  .replace_all(old="\t", new=" ")
  .split(" ")
  .filter(s => !s.is_empty())
  .map(s => s.to_owned())
  .to_array()
}

///|
async fn Board::services(self : Board) -> Map[String, String] {
  let table = self.shell("ps -o pid,ppid,args", [])
  let roles : Map[String, String] = Map([])
  let parents : Map[String, String] = Map([])
  for line in table.split("\n") {
    if fields(line) is [id, parent, cmd, .. rest] && cmd.has_prefix("/sbin/") {
      let name = cmd[6:].to_owned()
      if ["network", "manager", "dhcpd", "dnsd", "ntpd", "httpd"].contains(name) {
        if name is ("network" | "manager") {
          assert_true(rest.is_empty())
        }
        assert_false(roles.contains(name))
        roles[name] = id
        parents[name] = parent
      }
    }
  }
  assert_eq(roles.length(), 6)
  assert_eq(roles["manager"], self.log.manager)
  let native = self.shell(
    "/sbin/lepus ps; /sbin/lepus free; /sbin/lepus uptime; /sbin/lepus df; /sbin/lepus df /run; grep MemTotal /proc/meminfo",
    ["Memory total: ", "Uptime: ", "/\t", "/run\t"],
  )
  for role, id in roles {
    let parent = if role is ("network" | "manager") {
      "1"
    } else {
      roles["network"]
    }
    assert_eq(parents[role], parent)
    assert_true(
      native
      .split("\n")
      .any(l => {
        l.has_prefix(id + "\t" + parent + "\t") && l.has_suffix("\t" + role)
      }),
    )
  }
  let mut total = 0L
  let mut kernel = 0L
  for l in native.split("\n") {
    match fields(l) {
      ["Memory", "total:", n, "bytes"] => total = @string.parse_int64(n)
      ["MemTotal:", n, "kB"] => kernel = @string.parse_int64(n) * 1024L
      _ => ()
    }
  }
  assert_true(total > 0L)
  assert_eq(total, kernel)
  roles
}

///|
async fn Board::sockets(self : Board) -> Unit {
  let result = self.shell(
    "/sbin/lepus ss; echo TCP; cat /proc/net/tcp; echo UDP; cat /proc/net/udp",
    [],
  )
  guard result.split("TCP\n").to_array() is [snapshot, tables] &&
    tables.split("UDP\n").to_array() is [tcp, udp] else {
    fail("missing socket tables")
  }
  for
    (proto, table, state, port) in [
      ("tcp", tcp, "0A", 443),
      ("udp", udp, "07", 53),
    ] {
    let mut found = false
    for line in table.split("\n") {
      if fields(line) is [_, endpoint, _, status, ..] &&
        status == state &&
        endpoint.split(":").to_array() is [ip, p] &&
        @string.parse_int(p, radix=16) == port {
        let address = [6, 4, 2, 0]
          .map(i => @string.parse_int(ip[i:i + 2], radix=16).to_string())
          .join(".")
        assert_true(
          snapshot.split("\n").any(l => l == "\{proto}\t\{address}\t\{port}"[:]),
        )
        found = true
      }
    }
    assert_true(found)
  }
}

///|
async fn mac_at(dir : String, node : String) -> String {
  let file = dir + "/card.dtb"
  @fs.write_binary(file, region(dir + "/sd.img", 256 * 1048576, 2 * 1048576))
  let octets = fields(
    @utf8.decode(
      run("fdtget", [
        "-t",
        "bx",
        file,
        "/soc/ethernet@15100000/" + node,
        "mac-address",
      ]),
    )[:],
  )
  assert_eq(octets.length(), 6)
  assert_eq(@string.parse_int(octets[0], radix=16) & 1, 0)
  octets.map(s => if s.length() == 1 { "0" + s } else { s }).join(":")
}

///|
async test "rescue UART inspects live services and recovers individual workers" {
  let data = @lab.load(rescue_profile + "/boot.cpio")
  ignore(@lab.identity(rescue_profile, data, []))
  let names = @lab.hardware_layout(data)
  for name in ["bin/lsh", "bin/login", "etc/shadow"] {
    assert_false(names.contains(name))
  }
  assert_true(data.find(@lab.load("aarch64/lepus-serial")) is Some(_))
  card(
    "hardware-rescue",
    dir => {
      let mac = mac_at(dir, "mac@0")
      let check_mac = "echo MAC-$(cat /sys/class/net/eth0/address)-END"
      boot(
        dir,
        b => {
          let peer = @lab.upstream(b.group, b.wan)
          b.wake()
          ignore(
            b.shell(
              "busybox id -u; dmesg | busybox grep -m1 'Machine model'; ip link show dev lan0",
              ["0\n", "Machine model: Bananapi BPI-R3", ": lan0"],
            ),
          )
          b.sockets()
          ignore(
            b.shell(
              "busybox grep -F 'Copyright (c) 2026 MoonNetlink contributors' /usr/share/licenses/moonnetlink/LICENSE; echo NOTICE-$?",
              ["Copyright (c) 2026 MoonNetlink contributors", "NOTICE-0"],
            ),
          )
          ignore(
            b.shell(
              "/sbin/lepus help; /sbin/lepus version; /sbin/lepus dmesg | grep -m1 'Machine model'",
              [
                "Commands: help", "OpenLepus (release unavailable)", "Machine model: Bananapi BPI-R3",
              ],
            ),
          )
          ignore(
            b.shell(
              "/sbin/lepus ip link; /sbin/lepus ip addr; /sbin/lepus ip route; /sbin/lepus ip neigh",
              [
                "name=lan0", "name=wan", "address=10.42.0.1/24", "destination=10.42.0.0/24",
              ],
            ),
          )
          ignore(
            b.shell("/sbin/lepus ip link delete; echo READONLY-$?", [
              "READONLY-64",
            ]),
          )
          let ping = b.shell(
            "cat /proc/sys/net/ipv4/ping_group_range; /sbin/lepus ping 127.0.0.1; echo PING-$?; /sbin/lepus ping 127.0.0.999; echo BADPING-$?",
            [
              "Reply from 127.0.0.1: ", "PING-0", "Diagnostic unavailable:", "echo socket failed",
              "BADPING-1",
            ],
          )
          assert_true(ping.split("\n").any(l => fields(l) == ["0", "0"]))
          ignore(
            b.shell(
              "/sbin/lepus nslookup ready.openlepus.test 10.42.0.1; echo DNS-$?; /sbin/lepus nslookup missing.lan.test 10.42.0.1; echo MISSING-$?",
              [
                "Resolver: 10.42.0.1", "DNS-0", "DNS response code 3", "MISSING-1",
              ],
            ),
          )
          ignore(
            b.shell(
              "/sbin/lepus df /does-not-exist; echo FAILED-$?; /sbin/lepus free extra; echo INVALID-$?",
              ["filesystem reading unavailable", "FAILED-1", "INVALID-64"],
            ),
          )
          ignore(b.shell(check_mac, ["MAC-" + mac + "-END"]))
          ignore(
            b.shell("uname -r; free -m; pstree -p 1", [
              "6.18.67", "Mem:", "network",
            ]),
          )
          @async.with_timeout(15000, () => {
            while peer.acks == 0 {
              @async.sleep(100)
            }
          })
          ignore(
            b.shell("sleep 1; ip -4 addr show dev wan; ip route", [
              "inet 192.0.2.40/24", "default via 192.0.2.2 dev wan",
            ]),
          )
          ignore(
            b.shell(
              "/sbin/lepus nslookup lab.test 192.0.2.2; echo DNS-PEER-$?",
              [
                "lab.test A 192.0.2.77", "lab.test AAAA [2001:db8::77]", "DNS-PEER-0",
              ],
            ),
          )
          assert_eq(peer.queries, 2)
          ignore(
            b.shell("/sbin/lepus ping 192.0.2.2; echo PEER-$?", [
              "Reply from 192.0.2.2: ", "PEER-0",
            ]),
          )
          assert_eq(peer.replies, 1)
          peer.set_enabled(false)
          ignore(
            b.shell("/sbin/lepus ping 192.0.2.2; echo SILENT-$?", [
              "No reply from 192.0.2.2", "SILENT-1",
            ]),
          )
          assert_eq(peer.requests, 2)
          assert_eq(peer.replies, 1)
          let acks = peer.acks
          ignore(
            b.shell("test ! -e /run/wan.pid && echo WAN-NATIVE", ["WAN-NATIVE"]),
          )
          @async.with_timeout(35000, () => {
            while peer.acks == acks {
              @async.sleep(100)
            }
          })
          b.recover()
          b.send("exit")
          ignore(b.child_pid("init: serial rescue pid="))
          b.wake()
        },
        web=true,
        upstream=true,
      )
      boot(
        dir,
        b => {
          ignore(@lab.upstream(b.group, b.wan))
          b.wake()
          ignore(b.shell(check_mac, ["MAC-" + mac + "-END"]))
          ignore(
            b.shell("sleep 4; ip -4 addr show dev wan; ldd /bin/busybox", [
              "inet 192.0.2.40/24", "libc.musl-aarch64.so.1",
            ]),
          )
          b.send("(sleep 2; kill -9 $$) & exec /bin/sh")
          ignore(b.expect([" # "]))
          ignore(b.child_pid("init: serial rescue pid="))
          b.wake()
          b.send("exit")
        },
        upstream=true,
      )
    },
    deadline=210000,
  )
  board(
    b => {
      b.wake()
      let text = b.shell("/sbin/lepus ping 192.0.2.2; echo OFFLINE-$?", [
        "Diagnostic unavailable:", "echo socket failed", "OFFLINE-1",
      ])
      assert_false(text.contains("No reply from"))
      b.web(identity=rescue_profile)
      b.send("exit")
    },
    target="hardware-rescue",
    web=true,
  )
}

///|
async fn Board::recover(b : Board) -> Unit {
  b.web(identity=rescue_profile)
  let stable = b.services()
  let id = stable["manager"]
  assert_true(@string.parse_int(id) > 1)
  ignore(b.shell("kill -STOP " + id + " && echo paused", ["paused"]))
  let r = @process.run(
    "curl",
    [
      "-q",
      "--noproxy",
      "*",
      "--cacert",
      @lab.artifact(rescue_profile + "/server.crt"),
      "--max-time",
      "2",
      "-s",
      "-o",
      "/dev/null",
      "-w",
      "%{http_code}",
      "https://127.0.0.1:" + b.port + "/api/v1/system",
    ],
    stdout=Collect,
  )
  assert_not_eq(r.stdout_text(), "200")
  b.log.expected = id
  b.send("kill -TERM " + id + "; kill -CONT " + id)
  ignore(b.expect(["init: reaped pid=" + id + " status="]))
  let replacement = b.child_pid("init: started pid=")
  assert_not_eq(replacement, id)
  b.web(identity=rescue_profile)
  stable["manager"] = replacement
  assert_eq(b.services(), stable)
  ignore(
    b.shell(
      "OPENLEPUS_ROLE=router OPENLEPUS_SERVICES=native OPENLEPUS_LAN=lan0 OPENLEPUS_WAN=wan /sbin/dhcpd --pid-file=/run/dhcp.pid lan0 10.42.0.1 255.255.255.0 10.42.0.100 10.42.0.150; echo DIRECT-DHCP-$?",
      ["DIRECT-DHCP-64"],
    ),
  )
  for
    (role, file) in [
      ("dhcpd", "dhcp"),
      ("dnsd", "dns"),
      ("httpd", "https"),
      ("ntpd", "ntp"),
    ] {
    let old = stable[role]
    ignore(
      b.shell(
        "kill -9 \{old}; while true; do p=$(cat /run/\{file}.pid 2>/dev/null); [ -n \"$p\" ] && [ \"$p\" != \{old} ] && kill -0 \"$p\" 2>/dev/null && break; sleep 1; done",
        [],
        timeout=25000,
      ),
    )
    b.web(identity=rescue_profile)
    let current = b.services()
    assert_not_eq(current[role], old)
    stable[role] = current[role]
    assert_eq(current, stable)
  }
  let old = stable["network"]
  b.log.expected = old
  b.send("kill -9 " + old)
  ignore(b.expect(["init: reaped pid=" + old + " status="]))
  let owner = b.child_pid("init: owner pid=")
  ignore(b.expect(["routing ready wan=wan lan=lan0"], timeout=30000))
  b.web(identity=rescue_profile)
  let current = b.services()
  assert_eq(current["network"], owner)
  for name, value in stable {
    assert_eq(current[name] == value, name == "manager")
  }
}
