///|
fn hardware_layout(data : Bytes) -> Array[String] raise {
  let list = @shared.open_archive(data).paths()
  for name in ["init", "etc/lepus-layout", "sbin/lepus", "sbin", "sbin/nft"] {
    assert_true(list.contains(name))
  }
  assert_true(list.search("sbin").unwrap() < list.search("sbin/nft").unwrap())
  for
    name in [
      "usr/sbin/nft", "router", "network", "lab", "observer", "usr/sbin/dnsmasq",
    ] {
    assert_false(list.contains(name))
  }
  assert_false(list.any(name => name.has_prefix("usr/sbin/lepus-")))
  list
}

///|
async fn Board::check_wired(self : Board, identity : String) -> Unit {
  guard identity.trim().split(" ").to_array()
    is ["Wired", "device", id, "certificate", "SHA256", pin] &&
    id.length() == 32 &&
    pin.length() == 64 else {
    fail("invalid wired identity")
  }
  let address = "127.0.0.1:" + self.port
  let cert = self.dir + "/wired.pem"
  let leaf = @async.with_timeout(15000, () => {
    @process.run(
      "openssl",
      ["s_client", "-connect", address, "-noservername"],
      stdin=Empty,
      stdout=Collect,
      stderr=Collect,
      accepted_exit_code=c => c == 0,
    ).stdout_binary()
  })
  let pem = @utf8.decode(leaf)
  guard pem.find("-----BEGIN CERTIFICATE-----") is Some(i) &&
    pem.find("-----END CERTIFICATE-----") is Some(j) &&
    j > i else {
    fail("missing TLS leaf")
  }
  @fs.write_text(cert, pem[i:j + 25].to_owned() + "\n")
  let fields = @utf8.decode(
    run("openssl", [
      "x509", "-in", cert, "-noout", "-nameopt", "RFC2253", "-subject", "-issuer",
      "-dates", "-fingerprint", "-sha256",
    ]),
  )
  let cn = "CN=OpenLepus Wired " + id.to_owned()
  guard fields.trim().split("\n").to_array()
    is [
      subject,
      issuer,
      "notBefore=Jan  1 00:00:00 2020 GMT",
      "notAfter=Jan  1 00:00:00 2040 GMT",
      digest,
    ] &&
    subject.to_owned() == "subject=" + cn &&
    issuer.to_owned() == "issuer=" + cn &&
    digest
    .to_owned()
    .replace_all(old=":", new="")
    .to_lower()
    .has_suffix("=" + pin.to_owned()) else {
    fail("wired certificate mismatch")
  }
  ignore(
    run("openssl", [
      "verify", "-check_ss_sig", "-verify_ip", "10.42.0.1", "-CAfile", cert, cert,
    ]),
  )
  let page = @utf8.decode(
    run("curl", [
      "-q",
      "--noproxy",
      "*",
      "--connect-to",
      "10.42.0.1:443:" + address,
      "--max-time",
      "15",
      "--cacert",
      cert,
      "--http1.1",
      "-si",
      "https://10.42.0.1/",
    ]),
  )
  assert_true(
    page.has_prefix("HTTP/1.1 200") || page.has_prefix("HTTP/1.0 200"),
    msg="expected HTTPS status 200",
  )
  assert_true(page.contains("OpenLepus"), msg="missing dashboard")
  assert_false(page.to_lower().contains("www-authenticate:"))
}

///|
async test "production UART stays log-only while HTTPS remains available" {
  let target = @env.get_env_var("OPENLEPUS_BPI_R3_TARGET").unwrap_or("hardware")
  guard target is ("hardware" | "tf-local") else {
    fail("select hardware or tf-local")
  }
  let identity = "device-" + target
  let data = @lab.load(identity + "/boot.cpio")
  let entries = hardware_layout(data)
  for
    name in [
      "bin/lsh", "bin/login", "etc/lepus-serial-credential", "etc/lepus-native-shell",
      "sbin/serial-rescue",
    ] {
    assert_false(entries.contains(name))
  }
  if target == "hardware" {
    ignore(@lab.identity(identity, data, []))
  }
  board(
    b => {
      for line in ["OPENLEPUS_UART_INPUT_SENTINEL", "root", "\u0003"] {
        b.send(line)
      }
      @async.sleep(3000)
      for
        text in [
          "OPENLEPUS_UART_INPUT_SENTINEL", "Press Enter to open the demo shell",
          "login: ", "Password: ", "lepus> ", "/ # ", "~ # ",
        ] {
        assert_false(b.log.uart.contains(text))
      }
      if target == "hardware" {
        b.web(identity~)
      } else {
        b.check_wired(b.log.identity)
      }
    },
    web=true,
    target~,
  )
}
