///|
async test "LAN lease events update live dashboards and survive a manager restart" {
  isolated(timeout=120000, (group, dir) => {
    let mut previous = None
    let mut offered = None
    let mut name = ""
    let mut ack = 0L
    let mut sent = 0L
    let result : @aqueue.Queue[String] = @aqueue.Queue(kind=DiscardOldest(1))
    defer result.close()
    wired_session(
      group,
      dir,
      "lease-events",
      clients=[42],
      last=150,
      radio=true,
      check_lease=true,
      (_, link, cmd) => {
        match cmd {
          "profile" => @lab.profile()
          "request" => {
            group.spawn_bg(() => {
              sent = @async.now()
              let ip = link.request(42, name, 3, offered, selected=true)
              ack = @async.now()
              if @lab.profile() == "native" {
                link.resolve(42, ip)
                link.lookup(42, ip, name, Some(ip))
                println("ACK to DNS ms " + (@async.now() - ack).to_string())
                if previous is Some(old) {
                  link.lookup(42, ip, old, None)
                }
                previous = Some(name)
              }
              result.put("10.42.0." + ip[3].to_string())
            })
            ""
          }
          "release" => {
            sent = @async.now()
            ignore(
              link.request(42, "", 7, offered, selected=true, unicast=true),
            )
            ""
          }
          "observed" | "released" => {
            let now = @async.now()
            println("Send to DOM ms " + (now - sent).to_string())
            if cmd == "released" {
              return ""
            }
            let address = result.get()
            println("ACK to DOM ms " + (now - ack).to_string())
            address
          }
          "expire" => {
            ignore(link.bind(42, "", seconds=8))
            ""
          }
          _ => {
            guard cmd.strip_prefix("offer ") is Some(host) else {
              fail("unknown lease step")
            }
            name = host.to_owned()
            offered = Some(link.request(42, name, 1, None))
            ""
          }
        }
      },
    )
  })
}
