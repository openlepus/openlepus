///|
#callsite(autofill(loc))
async fn first_setup(locale : String, loc~ : SourceLoc) -> Unit {
  if !enabled(!install, "installed EFI guest") {
    return
  }
  let lane : @lab.Topology = if locale == "zh-CN" {
    Background
  } else {
    Routing
  }
  board(lane~, loc~, b => {
    @async.with_timeout(300000, () => {
      let router = b.boot("router")
      ignore(router.until("routing ready"))
      let identity = b.identity(verify_tls=true)
      let html = @fs.read_text(image("admin/setup.html"))
      guard html.split_once("id=\"lan\"") is Some((_, field)) &&
        field.split_once(">https://") is Some((_, url)) &&
        url.split_once("/") is Some((host, _)) else {
        fail("missing offline LAN address")
      }
      let original = host.split(":").to_array()[0].to_owned()
      let client = b.boot("client")
      let mut previous = ""
      async fn connected(expected : String) -> Unit {
        // A reboot may renew the last committed lease before a factory
        // reset. Only the expected subnet transition can complete this step.
        @async.with_timeout(90000, () => {
          for ;; {
            let lease = client.until("^lease=", timeout=90000)
            guard lease.split(" ").to_array() is [ip, mask, gateway, dns] &&
              ip.has_prefix("lease=") &&
              mask == "mask=255.255.255.0" &&
              gateway.strip_prefix("gateway=") is Some(address) &&
              dns.to_owned() == "dns=" + address.to_owned() else {
              fail("invalid setup lease " + lease)
            }
            if address.to_owned() == expected {
              ignore(client.until("^relay ready$"))
              previous = expected
              break
            }
            guard previous != "" && address.to_owned() == previous else {
              fail("expected gateway " + expected + ", received " + lease)
            }
          }
        })
      }
      connected(original)
      b.browser("setup-" + locale, cmd => {
        match cmd {
          "original" => return original
          "move" => {
            ignore(router.until("settings pending"))
            connected("172.22.9.1")
          }
          "restore" => {
            ignore(router.until("settings restored", timeout=65000))
            connected(original)
          }
          "commit" => ignore(router.until("settings committed"))
          "reset" =>
            ignore(router.until("factory reset complete", timeout=150000))
          "factory" => {
            ignore(router.until("routing ready"))
            connected(original)
            assert_true(
              b.identity() == identity,
              msg="factory reset changed device identity",
            )
          }
          _ => fail("unexpected setup command")
        }
        ""
      })
    })
  })
}

///|
async test "offline first setup, interruption and factory reset in en-US" {
  first_setup("en-US")
}

///|
async test "offline first setup, interruption and factory reset in zh-CN" {
  first_setup("zh-CN")
}
