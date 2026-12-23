///|
/// Each Native test starts one Playwright process and one control client.
let channel : Ref[@pw.APIRequestContext?] = Ref(None)

///|
async fn control(body : String) -> String {
  guard channel.val is Some(client) else { fail("missing native lab") }
  @runner.request(client, "routing", data=body)
}

///|
async fn send(role : String, command : String) -> Unit {
  ignore(control(role + "\nsend\n" + command))
}

///|
async fn read(
  role : String,
  text : String,
  timeout~ : Int32 = 50000,
  live~ : Bool = false,
) -> String {
  control(
    role +
    (if live { "\nlive\n" } else { "\nexpect\n" }) +
    text +
    "\n" +
    timeout.to_string(),
  )
}

///|
async fn expect(role : String, text : String, timeout~ : Int32 = 50000) -> Unit {
  ignore(read(role, text, timeout~))
}

///|
async fn live(text : String) -> Unit {
  ignore(read("client", text, live=true, timeout=30000))
}

///|
let translated = "^probe source=192.0.2.2$"

///|
async fn main {
  guard @env.args() is [.., scenario, port, timeout] else {
    fail("Use moon test routing")
  }
  let client = @pw.driver().request().new_context(timeout=250000)
  channel.val = Some(client)
  defer @async.protect_from_cancel(() => client.dispose())
  if scenario == "rescue-peer" {
    return @async.with_timeout(@string.parse_int(timeout), () => {
      rescue_peer(port)
    })
  }
  let pin = @env.get_env_var("OPENLEPUS_PIN").unwrap_or("")
  let args : FixedArray[String] = if pin == "" {
    []
  } else {
    ["--ignore-certificate-errors-spki-list=" + pin]
  }
  let browser = @pw.driver().chromium().launch(channel="chrome", args~)
  defer @async.protect_from_cancel(() => browser.close())
  let lab : Lab = { browser, origin: "https://127.0.0.1:" + port, readers: [], }
  @async.with_timeout(@string.parse_int(timeout), () => {
    match scenario {
      "standalone" => standalone(browser, "http://127.0.0.1:" + port)
      "embedded" => embedded(lab)
      "forwarding" => {
        let page = lab.admin()
        page.locator("#update-toggle").click()
        page.locator("#show-restart:enabled").click()
        act("warm")
        page.locator("#do-restart").click()
      }
      "r3-en-US" | "r3-zh-CN" => board_operations(lab, scenario == "r3-en-US")
      "r3-reserve" | "r3-restore" => reservations(lab, scenario == "r3-restore")
      "r3-trial" | "r3-saved" => board_lan(lab, scenario == "r3-saved")
      "bpi-r3" => {
        let page = lab.admin()
        let network = lab.reload(page)
        if option("BPI_R3_TARGET") == "hardware" {
          assert_eq(json(network["settings"]["wan_mode"]), "Dhcp")
        }
        assert_eq(json(network["controller"]), "Current")
        assert_eq(json(network["leases"]), [])
      }
      "efi-probe" => upload_probe(browser)
      name if name.has_prefix("efi-") =>
        firmware(lab, name[4:].to_owned(), port)
      "interrupted" => interrupted(lab)
      "services" => services(lab)
      "lan-reboot" => lan_reboot(lab)
      "dns-pool" => dns_pool(lab)
      "lease-events" => lease_events(lab)
      "activity" => activity(lab)
      "scope-shared" | "scope-separate" =>
        lan_scope(lab, scenario == "scope-shared")
      "reservation-ui" => reservation_ui(lab)
      "reservation-lease" => reservation_lease(lab)
      "restart" => restart_services(lab)
      "wan" => wan(lab)
      "absent" | "unknown" => inventory(lab, scenario == "absent")
      "read-only" | "offline" => wired(lab, scenario == "read-only")
      "storage" | "isolated" => connected(lab, scenario == "storage")
      _ => fail("unknown scenario " + scenario)
    }
    for (_, reader) in lab.readers {
      assert_false(reader.private_field)
    }
  })
}
