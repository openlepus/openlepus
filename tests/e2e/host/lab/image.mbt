///|
pub fn artifact(name : String) -> String {
  @shared.build_path(
    root,
    @env.get_env_var("OPENLEPUS_BUILD_DIR").unwrap_or(""),
    name,
  )
}

///|
pub async fn load(path : String) -> Bytes {
  @fs.read_binary(artifact(path))
}

///|
pub async fn identity(
  name : String,
  device : Bytes,
  others : Array[Bytes],
) -> String {
  let html = @fs.read_text(artifact(name + "/setup.html"))
  fn field(id : String) -> String raise {
    guard html.split("id=\"" + id + "\"").to_array() is [_, rest] &&
      rest.find(">") is Some(i) &&
      rest[i + 1:].find("<") is Some(n) &&
      n > 0 else {
      fail("missing setup field " + id)
    }
    rest[i + 1:i + 1 + n].to_owned()
  }
  for key in ["username", "password"] {
    assert_false(html.contains("id=\"" + key + "\""))
  }
  ignore(field("lan"))
  ignore(field("loopback"))
  let cert = @process.run(
    "openssl",
    [
      "x509",
      "-in",
      artifact(name + "/server.crt"),
      "-noout",
      "-subject",
      "-nameopt",
      "RFC2253",
      "-fingerprint",
      "-sha256",
    ],
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  )
  let fingerprint = field("fingerprint")
  guard cert.stdout_text().trim().split("\n").to_array() is [subject, hash] &&
    subject.to_owned() == "subject=CN=" + field("device") &&
    hash.has_suffix("=" + fingerprint) else {
    fail("certificate does not match setup card")
  }
  assert_true(device.find(b"etc/admin.users\x00") is None)
  for file in ["server.crt", "server.key"] {
    let contents = load(name + "/" + file)
    assert_true(device.find(contents) is Some(_), msg="missing device " + file)
    assert_true(
      others.every(other => other.find(contents) is None),
      msg="shared " + file,
    )
  }
  for image in [device, ..others] {
    assert_true(image.find(@utf8.encode(fingerprint)) is None)
  }
  fingerprint
}

///|
pub async fn check_https(
  dir : String,
  port : String,
  ca : String,
  first : Bool,
  firmware~ : Bool = false,
  recovery~ : Bool = false,
  card~ : Bool = false,
) -> String {
  let origin = "https://127.0.0.1:" + port
  let checks = if first {
    [("GET", "/", 200)]
  } else {
    [
      ("POST", "/api/v1/update", if firmware { 403 } else { 405 }),
      ("GET", "/api/v1/system", 200),
      ("POST", "/api/v1/wireless", if recovery { 409 } else { 403 }),
      ("POST", "/api/v1/config", if recovery { 409 } else { 403 }),
    ]
  }
  if card && !first {
    checks.append([
      ("GET", "/api/v1/listeners", 200),
      ("GET", "/api/v1/processes", 200),
      ("POST", "/api/v1/diagnostics/probe", 403),
      ("GET", "/api/v1/filesystems", 200),
    ])
  }
  for (meth, path, code) in checks {
    let result = @process.run(
      "curl",
      [
        "-q",
        "--noproxy",
        "*",
        "--http1.1",
        "--cacert",
        ca,
        "-sS",
        "--max-time",
        "8",
        "-X",
        meth,
        "-D",
        "-",
        "-o",
        "/dev/null",
        "-w",
        "%{http_code}",
        origin + path,
      ],
      stdout=Collect,
      accepted_exit_code=c => c == 0,
    )
    let headers = result.stdout_text()
    assert_true(
      headers.has_suffix(code.to_string()),
      msg="\{meth} \{path} expected \{code}, got " +
        headers[headers.length() - 3:].to_owned(),
    )
    assert_false(headers.to_lower().contains("www-authenticate:"))
  }
  if !first {
    return ""
  }
  spki(dir, ca)
}

///|
pub async fn spki(dir : String, ca : String) -> String {
  let file = dir + "/key"
  for
    args in [
      ["x509", "-in", ca, "-pubkey", "-noout", "-out", file],
      ["pkey", "-pubin", "-in", file, "-outform", "DER", "-out", file + ".der"],
      ["dgst", "-sha256", "-binary", "-out", file + ".hash", file + ".der"],
    ] {
    ignore(@process.run("openssl", args, accepted_exit_code=c => c == 0))
  }
  @process.run(
    "openssl",
    ["base64", "-A", "-in", file + ".hash"],
    stdout=Collect,
    accepted_exit_code=c => c == 0,
  ).stdout_text()
}
