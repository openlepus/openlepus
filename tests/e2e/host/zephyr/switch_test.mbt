///|
priv struct Switch {
  group : @async.TaskGroup
  elf : String
  media : String
  port : String
  mut vm : @lab.Console?
  sockets : Array[@socket.Tcp]
  received : Array[Array[Bytes]]
  mut uart : String
  mut port_seq : Int32
  mut fault : Error?
}

///|
async fn Switch::stop(self : Switch) -> Unit {
  if self.vm is Some(vm) {
    self.vm = None
    for s in self.sockets {
      s.close()
    }
    self.sockets.clear()
    self.received.clear()
    vm.machine.stop()
  }
}

///|
async fn Switch::boot(self : Switch) -> Unit {
  self.stop()
  self.uart = ""
  self.fault = None
  let args = [
    "-machine",
    "virt,secure=on,gic-version=3",
    "-cpu",
    "cortex-a53",
    "-display",
    "none",
    "-serial",
    "stdio",
    "-monitor",
    "none",
    "-global",
    "virtio-mmio.force-legacy=false",
    "-kernel",
    self.elf,
  ]
  let servers : Array[@socket.TcpServer] = []
  defer (for s in servers {
    s.close()
  })
  for i in 1..<=5 {
    let listener = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    servers.push(listener)
    let id = "p" + i.to_string()
    args.append([
      "-netdev",
      "stream,id=" +
      id +
      ",server=off,addr.type=inet,addr.host=127.0.0.1,addr.port=" +
      listener.local_addr().port.to_string(),
      "-device",
      "virtio-net-device,bus=virtio-mmio-bus." + i.to_string() + ",netdev=" + id,
    ])
  }
  args.append([
    "-netdev",
    "user,id=mgmt,restrict=on,hostfwd=tcp:127.0.0.1:" +
    self.port +
    "-10.0.2.15:80",
    "-device",
    "virtio-net-device,bus=virtio-mmio-bus.6,netdev=mgmt,mac=02:00:00:00:00:06",
    "-drive",
    "if=pflash,unit=1,format=raw,cache=writethrough,file=" +
    self.media.replace_all(old=",", new=",,"),
  ])
  let vm = @lab.console(self.group, args, on_chunk=chunk => {
    let text = self.uart + chunk
    self.uart = text[(text.length() - 65536).max(0):].to_owned()
  })
  self.vm = Some(vm)
  @async.with_timeout(10000, () => {
    for server in servers {
      let socket = server.accept()
      self.sockets.push(socket)
      let inbox = []
      self.received.push(inbox)
      self.group.spawn_bg(no_wait=true, () => {
        try {
          for ;; {
            let data = @network.packet(socket)
            guard inbox.length() < 512 else {
              fail("switch port queue overflow")
            }
            inbox.push(data)
          }
        } catch {
          err =>
            if self.vm is Some(active) && physical_equal(active, vm) {
              self.fault = Some(err)
            }
        }
      })
    }
    ignore(vm.until("P3 ready", timeout=7000))
  })
}

///|
async fn Switch::exchange(
  self : Switch,
  id : Int32,
  frame : Bytes,
  wait~ : Int32 = 100,
  uart~ : Bool = false,
) -> Array[Array[Bytes]] {
  for frames in self.received {
    frames.clear()
  }
  if uart {
    self.uart = ""
  }
  @network.frame(self.sockets[id - 1], frame)
  if uart {
    @async.with_timeout(5000, () => {
      while !self.uart.contains("P4 in=") {
        @async.sleep(10)
      }
    })
  }
  if wait == 0 {
    for _ in 0..<500 {
      if !self.received[id - 1].is_empty() {
        break
      }
      @async.sleep(2)
    }
  } else {
    @async.sleep(wait)
  }
  if self.fault is Some(err) {
    raise err
  }
  self.received.map(xs => xs.copy())
}

///|
async test "Zephyr switch on five isolated Ethernet streams" {
  let elf = @env.get_env_var("OPENLEPUS_SWITCH_ELF").unwrap_or("")
  guard elf.has_prefix("/") && @fs.exists(elf) else {
    fail("set OPENLEPUS_SWITCH_ELF to the absolute path of the lab ELF")
  }
  let mode = @env.get_env_var("OPENLEPUS_SWITCH_MODE").unwrap_or("")
  let serve = mode == "--serve"
  let dir = if serve {
    @path.Path(elf).dirname().to_string()
  } else {
    @fs.tmpdir(prefix="openlepus-switch-")
  }
  defer @async.protect_from_cancel(() => {
    if !serve {
      @fs.remove(dir, recursive=true)
    }
  })
  let media = dir + "/switch-pflash.raw"
  if !@fs.exists(media) {
    let file = @fs.open(
      media,
      mode=WriteOnly,
      create_mode=CreateNew,
      permission=0o600,
    )
    defer file.close()
    file.write(Bytes::make(524288, 255))
    file.at(67108863L).write(b"\x00")
  }
  assert_true(@fs.kind(media, follow_symlink=false) is Regular)
  assert_eq(@fs.file_size(media), 67108864L)
  @async.with_task_group(group => {
    let sw : Switch = {
      group,
      media,
      elf,
      port_seq: 41000,
      port: @lab.free_port(),
      vm: None,
      sockets: [],
      received: [],
      uart: "",
      fault: None,
    }
    defer @async.protect_from_cancel(() => sw.stop())
    errdefer println(sw.uart[(sw.uart.length() - 800).max(0):])
    sw.boot()
    @stdio.stderr.text.write("Guest ready http://127.0.0.1:" + sw.port + "\n")
    if serve {
      assert_eq(sw.vm.unwrap().machine.child.wait(), 0)
      return
    }
    @async.with_timeout(240000, () => {
      match mode {
        "--network-only" => sw.network()
        "--vlans-only" => sw.vlans()
        "--dhcp-only" => sw.dhcp()
        "" => {
          sw.dhcp()
          sw.ports()
        }
        _ => fail("unknown switch mode")
      }
    })
  })
}
