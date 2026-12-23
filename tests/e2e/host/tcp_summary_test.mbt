///|
async test "packet diagnostics stay optional and bound to the disposable LAN" {
  let dir = workspace()
  defer @fs.remove(dir, recursive=true)
  assert_eq(subject("capture", [s(dir), 1234]), [[], "undefined", null, null])
  assert_true(
    subject("capture", [s(dir), 0, "both"]) is { "error": String(_), .. },
  )
  assert_true(
    subject("capture", [s(dir), 443, "arbitrary"]) is { "error": String(_), .. },
  )
  assert_eq(subject("capture", [s(dir), 1234, "guest"]), [
    [
      "-object",
      s("filter-dump,id=first,netdev=lan,maxlen=96,file=" + dir + "/first.pcap"),
    ],
    "function",
    null,
    null,
  ])
}

///|
let host = "127.0.0.1.46464"

///|
let user = "127.0.0.1.51991"

///|
let router = "10.42.0.1.443"

///|
let peer = "10.42.0.2.49341"

///|
fn frame(
  time : String,
  from : String,
  to : String,
  flags : String,
  bytes~ : Int32 = 0,
) -> String {
  "1790000001.\{time} IP \{from} > \{to}: Flags [\{flags}], seq 401533843, win 8192, length \{bytes}\n"
}

///|
async fn tcp(input : String, port~ : Int32 = 443) -> String {
  text(subject("tcp", [s(input), num(port)]))
}

///|
async test "summarize only the first forwarded flow, including a server FIN before reset" {
  let input = frame("421100", host, user, "R") +
    frame("422000", user, host, "S").replace_all(
      old="win 8192",
      new="win 8192, options [mss 1460,sackOK]",
    ) +
    frame("422700", host, user, "S.") +
    frame("423000", "127.0.0.1.51992", host, "S") +
    frame("424000", host, "127.0.0.1.51992", "R.") +
    frame("425000", user, host, "P.", bytes=155) +
    frame("501000", host, user, "F.") +
    frame("502000", user, host, "R") +
    frame("504000", user, host, "S")
  assert_eq(
    tcp(input, port=46464),
    "first-close=s>c:F@79ms observed-bytes(c>s/s>c)=155/0 0:c>s:S/0 1:s>c:S./0 3:c>s:P./155 79:s>c:F./0 80:c>s:R/0",
  )
}

///|
async test "ignore unrelated endpoints, malformed lines, fragments and private data" {
  let invalid = frame("100000", user, router, "S") +
    frame("100000", peer, "10.42.0.3.443", "S") +
    frame("100000", "10.42.0.300.1234", router, "S") +
    frame("100000", peer, router, "S.").replace_all(
      old="length 0",
      new="[|tcp]",
    ) +
    "tcpdump: private text\nAuthorization: Basic secret\n" +
    frame("100000", router, peer, "F.")
  assert_eq(tcp(invalid), "no-syn")
  let syn = frame("200000", peer, router, "S")
  assert_eq(
    tcp(syn + invalid + frame("204000", peer, router, "R.")),
    "first-close=c>s:R@4ms observed-bytes(c>s/s>c)=0/0 0:c>s:S/0 4:c>s:R./0",
  )
  assert_eq(tcp(syn), "first-close=none observed-bytes(c>s/s>c)=0/0 0:c>s:S/0")
}

///|
async test "bound packet output without losing the first close" {
  let out = tcp(
    frame("100000", peer, router, "S") +
    frame("100100", router, peer, ".", bytes=1).repeat(500) +
    frame("202000", router, peer, "R."),
  )
  assert_true(
    out.has_prefix("first-close=s>c:R@102ms ") && out.has_suffix(" ..."),
  )
  assert_true(out.contains("observed-bytes(c>s/s>c)=0/500"))
  assert_true(out.length() < 800)
}
