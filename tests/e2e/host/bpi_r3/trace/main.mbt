///|
const LIMIT = 524288

///|
fn wired(line : String) -> (String, String) raise {
  guard line.split(" ").to_array()
    is ["Wired", "device", id, "certificate", "SHA256", pin] &&
    id.length() == 32 &&
    pin.length() == 64 &&
    (id.to_owned() + pin.to_owned())
    .iter()
    .all(c => c is ('a'..<='f' | '0'..<='9')) else {
    fail("unexpected wired identity")
  }
  (id.to_owned(), pin.to_owned())
}

///|
fn classify(text : String) -> String? raise {
  let lower = text.to_lower()
  for
    marker in [
      "system halt!", "panic at pc", "kernel panic", "init: fatal", "out of memory: killed process",
      "tftp from server", "using default environment", "mt7986>", "u-boot>", "bad data hash",
      "sha256 error!", "mmc fail to send stop cmd",
    ] {
    if lower.contains(marker) {
      fail("unexpected UART event")
    }
  }
  if lower.has_prefix("error:") || text.has_prefix("=>") {
    fail("unexpected UART event")
  }
  if text.has_prefix("NOTICE:") {
    let item = text[7:].trim()
    if item == "WDT: Cold boot" {
      return Some("cold")
    }
    if item.has_prefix("BL2: v") {
      guard item.contains("mt7986-sdmmc") || item.contains("openlepus-sd-") else {
        fail("unexpected BL2")
      }
      return Some("BL2")
    }
  }
  if text.has_prefix("U-Boot 20") &&
    text.length() >= 12 &&
    text[9] is ('0'..<='9') &&
    text[10] is ('0'..<='9') &&
    text[11] == '.' {
    return Some("U-Boot")
  }
  if text.has_prefix("MMC read:") {
    guard text.split(" ").to_array()
      is [
        "MMC",
        "read:",
        "dev",
        "#",
        "0,",
        "block",
        "#",
        block,
        "count",
        n,
        "...",
        read,
        "blocks",
        "read:",
        "OK",
      ] &&
      n == read &&
      !n.is_empty() &&
      n[0] != '0' &&
      n.iter().all(c => c is ('0'..<='9')) else {
      fail("incomplete MMC read")
    }
    guard block.strip_suffix(",") is Some(number) else { fail("bad block") }
    return Some(number.to_owned())
  }
  for name in ["kernel", "ramdisk", "fdt"] {
    if text.has_prefix("## Loading " + name + " (any) from FIT Image ") {
      return Some(name)
    }
  }
  for
    literal in [
      "F0: 102B 0000", "F5: 0000 0000", "Verifying Hash Integrity ... sha256+ OK",
      "Starting kernel ...", "init: ready pid=1", "BPI-R3 microSD state and switch ports ready",
      "https ready", "routing ready wan=wan lan=lan0",
    ] {
    if text == literal {
      return Some(literal)
    }
  }
  for
    prefix in [
      "F0:", "F5:", "Reading from MMC", "Reading from redundant MMC", "Loading Environment from MMC",
      "Verifying Hash Integrity",
    ] {
    if text.has_prefix(prefix) {
      fail("unexpected UART event")
    }
  }
  None
}

///|
fn trace(
  profile : String,
  data : Bytes,
  paired~ : Bool = false,
) -> String raise {
  guard data.length() <= LIMIT else { fail("capture too large") }
  let steps = [
    "F0: 102B 0000", "F5: 0000 0000", "BL2", "cold", "U-Boot", "env", "env", "131072",
  ]
  match profile {
    "raw" => steps.append(["262144", "524288"])
    "fit" =>
      for name in ["kernel", "ramdisk", "fdt"] {
        steps.append([name, "Verifying Hash Integrity ... sha256+ OK"])
      }
    _ => fail("choose raw or fit")
  }
  steps.append(["Starting kernel ...", "init: ready pid=1"])
  if paired {
    steps.push("identity")
  }
  steps.append([
    "BPI-R3 microSD state and switch ports ready", "https ready", "routing ready wan=wan lan=lan0",
  ])
  let mut i = 0
  let mut reading = false
  let mut identity = ""
  for
    line in @utf8.decode_lossy(data).replace_all(old="\r", new="\n").split("\n") {
    let mut text = line.trim().to_owned()
    if text.is_empty() {
      continue
    }
    if steps.get(i) == Some("env") &&
      !reading &&
      text.strip_prefix("Loading Environment from MMC...") is Some(rest) {
      reading = true
      text = rest.trim().to_owned()
    }
    let event = if reading {
      if text == "unable to read ssr" {
        continue
      }
      guard text
        is ("Reading from MMC(0)... OK" | "Reading from redundant MMC(0)... OK") else {
        fail("incomplete environment read")
      }
      reading = false
      Some("env")
    } else if paired && text.has_prefix("Wired device") {
      ignore(wired(text))
      identity = text
      Some("identity")
    } else {
      classify(text)
    }
    if event is Some(name) {
      guard steps.get(i) == Some(name) else {
        fail("unexpected UART event before " + steps.get(i).unwrap_or("end"))
      }
      i += 1
    }
  }
  guard i == steps.length() else { fail("missing " + steps[i]) }
  identity
}

///|
async fn capture(path : String, limit : Int32) -> Bytes {
  guard @fs.kind(path, follow_symlink=false) is Regular else {
    fail("expected regular file")
  }
  let data = @process.run(
    "dd",
    [
      "if=" + path,
      "iflag=nofollow,nonblock,count_bytes",
      "count=" + (limit + 1).to_string(),
      "status=none",
    ],
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=c => c == 0,
  ).stdout_binary()
  guard data.length() > 0 && data.length() <= limit else {
    fail("invalid capture length")
  }
  data
}

///|
async fn observation(
  profile : String,
  log : String,
  leaf : String,
) -> (Bytes, Bytes) {
  let data = capture(log, LIMIT)
  let (id, pin) = wired(trace(profile, data, paired=true))
  let pem = capture(leaf, 16384)
  let dir = @fs.tmpdir(prefix="r3-leaf-")
  defer @fs.remove(dir, recursive=true)
  let cert = dir + "/leaf.pem"
  @fs.write_binary(cert, pem)
  async fn openssl(args : Array[String]) -> String {
    @process.run("openssl", args, stdout=Collect, stderr=Collect, accepted_exit_code=c => {
      c == 0
    }).stdout_text()
  }
  let normalized = openssl(["x509", "-in", cert])
  guard @utf8.decode(pem).replace_all(old="\r\n", new="\n").trim() ==
    normalized.trim() else {
    fail("expected one certificate")
  }
  let fields = openssl([
    "x509", "-in", cert, "-noout", "-nameopt", "RFC2253", "-subject", "-issuer",
    "-dates", "-fingerprint", "-sha256",
  ])
  let cn = "CN=OpenLepus Wired " + id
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
    .has_suffix("=" + pin) else {
    fail("wired certificate mismatch")
  }
  ignore(
    openssl([
      "verify", "-check_ss_sig", "-verify_ip", "10.42.0.1", "-CAfile", cert, cert,
    ]),
  )
  (data, @utf8.encode(normalized))
}

///|
async fn main {
  match @env.args() {
    [_, profile] => {
      let buf = @buffer.Buffer()
      let mut count = 0
      while @stdio.stdin.read() is Some(chunk) {
        count += chunk.length()
        if count > LIMIT {
          fail("capture too large")
        }
        buf.write_bytesview(chunk)
      }
      ignore(trace(profile, buf.to_bytes()))
      println("Ordered TF startup markers complete")
    }
    [_, profile, a, ca, b, cb] => {
      async fn verify() {
        let first = observation(profile, a, ca)
        let second = observation(profile, b, cb)
        assert_true(first.0 != second.0 && first.1 == second.1)
      }
      verify() catch {
        _ => fail("Cannot verify the TF traces and wired certificates")
      }
      println("Both TF traces match the same wired certificate")
    }
    _ => fail("invalid arguments")
  }
}
