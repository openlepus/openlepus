///|
priv struct Clients {
  link : Link
  owners : Map[Bytes, Int32]
  probes : Array[Bytes]
}

///|
async fn Clients::reply(
  self : Clients,
  req : Exchange,
  nak~ : Bool = false,
  grant? : Exchange,
) -> Bytes {
  let f = self.link.next_response(
    self.owners,
    self.probes,
    timeout=self.link.timeout,
  )
  self.link.verify(req, f, nak~, grant?)
}

///|
async fn Clients::resolve(self : Clients, n : Int32, ip : Bytes) -> Unit {
  self.link.resolve(n, ip)
  self.owners[ip] = n
}

///|
async fn Clients::batch(self : Clients, reqs : Array[Exchange]) -> Array[Bytes] {
  let replies : Map[Bytes, Bytes] = Map([])
  for _ in reqs {
    let f = self.link.next_response(
      self.owners,
      self.probes,
      timeout=self.link.timeout,
    )
    let xid = f[46:50].to_owned()
    guard !replies.contains(xid) &&
      reqs.iter().filter(r => r.xid == xid).to_array().last() is Some(req) else {
      fail("unexpected or duplicate DHCP reply")
    }
    replies[xid] = self.link.verify(req, f)
  }
  reqs.map(r => replies[r.xid])
}

///|
async fn Clients::select(
  self : Clients,
  n : Int32,
  id? : Bytes,
  seconds? : Int32,
  split~ : Bool = false,
  large~ : Bool = false,
) -> (Bytes, Exchange) {
  let discover = self.link.send_dhcp(n, 1, id?, seconds?, split~, large~)
  let ip = self.reply(discover)
  let select = self.link.send_dhcp(
    n,
    3,
    id?,
    seconds?,
    split~,
    large~,
    xid=discover.xid,
    server=self.link.scope.server,
    wanted=ip,
  )
  assert_eq(self.reply(select), ip)
  self.resolve(n, ip)
  (ip, select)
}

///|
pub async fn check_occupied(link : Link) -> Unit {
  let c : Clients = { link, owners: Map([]), probes: [], }
  let first = link.scope.first
  c.resolve(240, first)
  let discover = link.send_dhcp(241, 1, id=duid(241), wanted=first)
  let alternative = c.reply(discover)
  assert_not_eq(alternative, first)
  assert_true(c.probes.contains(first))
  ignore(
    c.reply(
      link.send_dhcp(
        241,
        3,
        id=duid(241),
        xid=discover.xid,
        wanted=alternative,
        server=link.scope.server,
      ),
    ),
  )
  c.resolve(241, alternative)
  let used = [first, alternative]
  for n in [242, 243] {
    let req = link.send_dhcp(n, 1)
    let address = c.reply(req)
    assert_false(used.contains(address))
    used.push(address)
    ignore(
      c.reply(
        link.send_dhcp(
          n,
          3,
          xid=req.xid,
          wanted=address,
          server=link.scope.server,
        ),
      ),
    )
  }
  ignore(link.send_dhcp(244, 1, wanted=first))
  link.quiet()
  assert_eq(
    c.reply(link.send_dhcp(241, 3, id=duid(241), ci=alternative, unicast=true)),
    alternative,
  )
  c.resolve(240, first)
}

///|
pub async fn check_dhcp(link : Link) -> Unit {
  let c : Clients = { link, owners: Map([]), probes: [], }
  let first = link.scope.first
  let spare = link.scope.spare
  let wrong = b"\x0b\x2a\x00\x64"
  let reference = link.reference
  ignore(link.send_dhcp(1, 3, wanted=first))
  link.quiet()
  let (ip, lease) = c.select(1)
  link.transmit(lease)
  ignore(c.reply(lease))
  ignore(c.reply(link.send_dhcp(1, 3, wanted=ip)))
  async fn renew() {
    ignore(c.reply(link.send_dhcp(1, 3, ci=ip, unicast=true)))
  }
  renew()
  ignore(c.reply(link.send_dhcp(1, 3, ci=ip)))
  c.resolve(4, spare)
  ignore(c.reply(link.send_dhcp(4, 8, ci=spare, unicast=true, router=false)))
  c.owners.remove(spare)
  let b = duid(2)
  let competing = link.send_dhcp(2, 1, id=b)
  let offered = c.reply(competing)
  ignore(
    link.send_dhcp(2, 3, id=b, xid=competing.xid, server=spare, wanted=offered),
  )
  link.quiet()
  ignore(link.send_dhcp(1, 3, invalid=true))
  link.quiet()
  renew()
  let requests = [
    link.send_dhcp(2, 1, id=b, flood=false),
    link.send_dhcp(3, 1, id=b""),
  ]
  let offers = c.batch(requests)
  assert_true(ip != offers[0] && ip != offers[1] && offers[0] != offers[1])
  link.transmit(requests[0])
  assert_eq(c.reply(requests[0]), offers[0])
  let selected = []
  for i, r in requests {
    selected.push(
      link.send_dhcp(
        r.n,
        3,
        id=r.id,
        xid=r.xid,
        flood=r.flood,
        server=link.scope.server,
        wanted=offers[i],
      ),
    )
  }
  let pair = c.batch(selected)
  let ip_b = pair[0]
  let ip_c = pair[1]
  c.resolve(2, ip_b)
  c.resolve(3, ip_c)
  let start = @async.now()
  let renewals = c.batch([
    link.send_dhcp(1, 3, ci=ip, unicast=true),
    link.send_dhcp(2, 3, id=b, ci=ip_b, unicast=true),
    link.send_dhcp(3, 3, id=b"", ci=ip_c, unicast=true),
  ])
  assert_eq(renewals, [ip, ip_b, ip_c])
  assert_true(@async.now() - start < link.timeout.to_int64())
  let same = duid(1)
  let seconds = if reference { None } else { Some(8) }
  let (fourth, _) = c.select(1, id=same, seconds?, split=true)
  assert_false(renewals.contains(fourth))
  let early = link.send_dhcp(1, 3, id=same, ci=fourth, unicast=true, seconds?)
  ignore(c.reply(early, nak=reference))
  if reference {
    ignore(
      c.reply(
        link.send_dhcp(1, 3, id=same, ci=fourth, unicast=true, split=true),
      ),
    )
  } else {
    let extended = link.send_dhcp(1, 3, id=same, ci=fourth, unicast=true)
    ignore(c.reply(extended))
    link.transmit(early)
    ignore(c.reply(early, grant=extended))
    c.resolve(4, spare)
    ignore(c.reply(link.send_dhcp(4, 8, ci=spare)))
    c.owners.remove(spare)
  }
  c.owners.remove(ip_b)
  ignore(link.send_dhcp(4, 1, wanted=ip_b))
  link.quiet()
  renew()
  ignore(
    link.send_dhcp(
      3,
      7,
      id=b"",
      ci=ip_c,
      server=link.scope.server,
      unicast=true,
    ),
  )
  c.owners.remove(ip_c)
  let large = @lab.join_bytes([b"\x00", Bytes::make(258, 97)])
  if !reference {
    assert_eq(c.select(7, id=large, large=true).0, ip_c)
    ignore(
      link.send_dhcp(
        7,
        7,
        id=large,
        ci=ip_c,
        server=link.scope.server,
        unicast=true,
      ),
    )
    c.owners.remove(ip_c)
  }
  let discover = link.send_dhcp(4, 1, seconds=8)
  assert_eq(c.reply(discover), ip_c)
  let selecting = link.send_dhcp(
    4,
    3,
    xid=discover.xid,
    wanted=ip_c,
    server=link.scope.server,
    seconds=8,
  )
  let rival = link.send_dhcp(
    5,
    3,
    id=b"",
    wanted=ip_c,
    server=link.scope.server,
    flood=false,
  )
  link.transmit(selecting)
  ignore(c.reply(selecting))
  ignore(c.reply(rival, nak=true))
  ignore(c.reply(selecting))
  ignore(link.send_dhcp(5, 1, id=b""))
  link.quiet()
  @async.sleep(if reference { 9000 } else { 9200 })
  if reference {
    ignore(link.send_dhcp(5, 1, id=b""))
    link.quiet()
    ignore(
      link.send_dhcp(4, 7, ci=ip_c, server=link.scope.server, unicast=true),
    )
  }
  let holder = if reference { 5 } else { 7 }
  let key = if reference { b"" } else { large }
  assert_eq(c.select(holder, id=key, large=!reference).0, ip_c)
  ignore(
    link.send_dhcp(
      holder,
      4,
      id=key,
      wanted=ip_c,
      server=link.scope.server,
      flood=false,
    ),
  )
  c.owners.remove(ip_c)
  let attempt = link.send_dhcp(6, 1, wanted=ip_c)
  if reference {
    assert_eq(c.reply(attempt), ip_c)
  } else {
    ignore(link.send_dhcp(7, 1, id=large, large=true))
    ignore(link.send_dhcp(8, 1, wanted=fourth))
    link.quiet()
    ignore(c.reply(link.send_dhcp(1, 3, id=same, ci=fourth, unicast=true)))
  }
  renew()
  for (n, id) in [(3, b""), (1, lease.id), (2, b)] {
    let req = link.send_dhcp(n, 3, id~, wanted=wrong, flood=false)
    if reference && n == 3 {
      link.quiet()
    } else {
      ignore(c.reply(req, nak=true))
    }
  }
}
