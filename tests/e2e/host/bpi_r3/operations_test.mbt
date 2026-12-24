///|
async fn Board::operations(
  b : Board,
  scenario : String,
  addr~ : String = "",
  saved~ : String = "",
) -> String {
  let id = b.log.identity
  b.check_wired(id)
  let pem = b.dir + "/wired.pem"
  let original = @fs.read_binary(pem)
  let pin = @lab.spki(b.dir, pem)
  let label = @shared.tf_label(
    @shared.open_archive(@lab.load("device-tf-local/boot.cpio")),
  )
  ignore(
    run("moon", [
      "-C", "tests/e2e/browser", "build", "routing/probe", "--deny-warn",
    ]),
  )
  let mut state = ""
  @lab.run_browser(
    b.group,
    [
      "run",
      "routing",
      "--target",
      "js",
      "--deny-warn",
      "--",
      "r3-" + scenario,
      b.port,
      "225000",
    ],
    {
      "OPENLEPUS_PIN": pin,
      "OPENLEPUS_LABEL": label,
      "OPENLEPUS_ADDRESS": addr,
      "OPENLEPUS_SAVED": saved,
    },
    (path, cmd) => {
      guard path == "/routing" else { fail("unexpected controller path") }
      match cmd {
        "arm" => {
          b.healthy()
          b.log.allowed += 1
        }
        "reset" | "restart" => {
          ignore(b.expect(["BROM: SD boot"], err=true))
          let markers = ["Wired device ", "routing ready wan=wan lan=lan0"]
          if cmd == "reset" {
            markers.push("factory reset complete")
          }
          ignore(b.expect(markers))
          assert_true(b.log.identity == id)
          b.check_wired(id)
          assert_true(@fs.read_binary(pem) == original)
        }
        data if data.has_prefix("save ") => state = data[5:].to_owned()
        _ => fail("unexpected TF operation")
      }
      ""
    },
  )
  state
}

///|
async fn operations(locale : String) -> Unit {
  card(
    "tf-local",
    dir => boot(dir, b => ignore(b.operations(locale)), web=true, reboot=true),
    deadline=240000,
  )
}

///|
async test "TF restart and reset retain the wired identity in en-US" {
  operations("en-US")
}

///|
async test "TF restart and reset retain the wired identity in zh-CN" {
  operations("zh-CN")
}

///|
async test "TF reservations protect released addresses and restore lease DNS" {
  card(
    "tf-local",
    dir => {
      let fixed = b"\x0a\x2a\x00\x96"
      let mut id = ""
      let mut gateway = b""
      let mut occupied = b""
      let mut saved = ""
      boot(dir, b => {
        id = b.log.identity
        assert_true(id.has_prefix("Wired device "))
        let l = link(b, gateway~)
        defer l.socket.close()
        occupied = l.bind(2, "Guest", requested=b"\x0a\x2a\x00\x64")
        assert_not_eq(occupied, fixed)
        l.lookup(2, occupied, "guest", Some(occupied))
        gateway = l.gateway
      })
      boot(
        dir,
        b => {
          assert_true(b.log.identity == id)
          saved = b.operations(
            "reserve",
            addr="10.42.0." + occupied[3].to_string(),
          )
          assert_false(saved.is_empty())
        },
        web=true,
      )
      boot(dir, b => {
        assert_true(b.log.identity == id)
        let l = link(b, gateway~, seq=100)
        defer l.socket.close()
        let reader = l.bind(3, "Reader", requested=fixed)
        assert_not_eq(reader, fixed)
        l.lookup(3, reader, "guest", Some(occupied))
        async fn claim() -> Unit {
          assert_eq(l.bind(1, "Fixed"), fixed)
          l.lookup(3, reader, "fixed", Some(fixed))
        }
        claim()
        ignore(l.request(1, "", 7, Some(fixed), selected=true, unicast=true))
        l.lookup(3, reader, "fixed", None, previous=fixed)
        l.lookup(3, reader, "reader", Some(reader))
        l.lookup(3, reader, "fixed", None)
        assert_not_eq(l.bind(4, "", requested=fixed), fixed)
        claim()
      })
      boot(
        dir,
        b => {
          assert_true(b.log.identity == id)
          ignore(b.operations("restore", saved~))
        },
        web=true,
      )
    },
    deadline=240000,
  )
}
