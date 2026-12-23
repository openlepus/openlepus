///|
fn broadcast(vid : Int32) -> Bytes {
  let base = @network.all +
    b"\x02\x00\x00\x00\x00\x2a\x88\xb5" +
    Bytes::make(46, 0x35)
  if vid == 0 {
    base
  } else {
    tag(base, vid)
  }
}

///|
async fn Switch::check_ports(self : Switch, profile : String) -> Unit {
  let expected = match profile {
    "none" => [-1, -1, -1, -1, -1]
    "all" => [-1, 0, 0, 0, 0]
    "vlan" => [-1, 0, -1, -1, 10]
    "isolated" => [-1, -1, -1, -1, 10]
    "trunk" => [-1, 0, 0, 0, 1]
    "disabled" => [-1, -1, 0, 0, 1]
    _ => fail(profile)
  }
  let packets = self.exchange(1, broadcast(0), wait=120, uart=true)
  for i, vid in expected {
    assert_eq(
      packets[i],
      if vid < 0 {
        []
      } else {
        [broadcast(vid)]
      },
      msg=profile + " on port " + (i + 1).to_string(),
    )
  }
}

///|
async fn Switch::ports(self : Switch) -> Unit {
  self.boot()
  self.ui("ports", cmd => {
    if cmd == "conflict" {
      ignore(self.state(body=Bytes::make(24, 0), status=403, header=false))
      let current = self.state()
      assert_eq(current.length(), 5860)
      ignore(self.post(current, 5, 2, vid=4095, status=400))
      ignore(self.post(current, 5, 2, vid=1))
      ignore(self.post(self.state(), 0, 2))
    } else {
      self.check_ports(cmd)
    }
    ""
  })
  ignore(self.save(5, 3, 0, tags=[1]))
  self.check_ports("trunk")
  let confirmed = self.save(2, 0, 1)
  self.check_ports("disabled")
  self.boot()
  self.check_ports("disabled")
  let restored = self.state()
  assert_eq(@lab.u16(restored, 24), 0)
  for p in 0..<5 {
    let start = 4 + p * 64
    assert_eq(
      restored[start:start + 20].to_owned(),
      confirmed[start:start + 20].to_owned(),
    )
  }
  let trial = self.post(restored, 2, 2, vid=1)
  self.check_ports("trunk")
  ignore(self.post(trial, 3, 2, vid=2, status=409))
  self.boot()
  self.check_ports("disabled")
  ignore(self.post(trial, 0, 1, status=409))
  self.ui("abandon", cmd => fail(cmd))
  self.check_ports("trunk")
  @async.sleep(16500)
  self.check_ports("disabled")
  assert_eq(@lab.u16(self.state(), 26), 2)
  self.flash_recovery()
}

///|
/// Only the disposable mode reaches this function. Stop QEMU before
/// changing the commit word or the contents of either record.
async fn Switch::flash_recovery(self : Switch) -> Unit {
  self.stop()
  let (at, record) = {
    let file = @fs.open(self.media, mode=ReadWrite)
    defer file.close()
    let first = file.at(0L).read_exactly(212)
    let second = file.at(262144L).read_exactly(212)
    let (at, newest) = if read32(second, 4).reinterpret_as_uint() >
      read32(first, 4).reinterpret_as_uint() {
      (262144L, second)
    } else {
      (0L, first)
    }
    file.at(at + 208L).write(Bytes::make(4, 255))
    (at, newest.to_fixedarray())
  }
  self.boot()
  self.check_ports("trunk")
  self.stop()
  {
    let file = @fs.open(self.media, mode=ReadWrite)
    defer file.close()
    record[10] = record[10] ^ 1
    file.at(at).write(Bytes::from_array(record))
  }
  self.boot()
  self.check_ports("trunk")
  ignore(self.save(2, 0, 1))
  self.boot()
  self.check_ports("disabled")
  let vm = self.vm.unwrap()
  vm.machine.child.stdin.write(b"F")
  ignore(vm.until("P6 interrupt armed", timeout=5000))
  self.ui("interrupt", cmd => fail(cmd))
  self.boot()
  self.check_ports("disabled")
}
