///|
pub fn profile() -> String raise {
  guard @env.get_env_var("OPENLEPUS_EFI").unwrap_or("") == "" &&
    @env.get_env_var("OPENLEPUS_DIRECT_EFI").unwrap_or("") == "" else {
    fail("Use the firmware suite for installed images")
  }
  let name = @env.get_env_var("OPENLEPUS_SERVICES").unwrap_or("combined")
  guard name is ("combined" | "split" | "native" | "dhcp" | "dns") else {
    fail("unknown service profile")
  }
  name
}

///|
pub async fn wired_image(
  dir : String,
  image~ : String = "wired/boot.cpio",
  services? : String,
) -> String {
  let base = artifact(image)
  let workers = match (if services is Some(s) { s } else { profile() }) {
    "dhcp" => ["dhcp"]
    "dns" => ["dns"]
    "native" => ["dhcp", "dns"]
    _ => return base
  }
  let buf = @buffer.Buffer()
  buf.write_bytesview(@fs.read_binary(base))
  for worker in workers {
    buf.write_bytesview(load(worker + ".cpio"))
  }
  let path = dir + "/services.cpio"
  @fs.write_binary(path, buf.to_bytes())
  path
}

///|
pub fn qemu(image : String, cmd : String) -> Array[String] {
  [
    "-machine",
    "virt,accel=tcg",
    "-cpu",
    "cortex-a57",
    "-m",
    "256M",
    "-nodefaults",
    "-no-user-config",
    "-display",
    "none",
    "-monitor",
    "none",
    "-serial",
    "stdio",
    "-device",
    "virtio-rng-device",
    "-kernel",
    artifact("kernel/out/arch/arm64/boot/Image"),
    "-initrd",
    image,
    "-append",
    "console=ttyAMA0 earlycon=pl011,0x09000000 rdinit=/init " + cmd,
  ]
}

///|
pub fn link(
  args : Array[String],
  name : String,
  mac : String,
  endpoint : String,
  control~ : Bool = false,
) -> Unit {
  args.append([
    "-netdev",
    "stream,id=" + name + "," + endpoint,
    "-device",
    "virtio-net-device,netdev=" +
    name +
    ",mac=52:54:00:00:" +
    mac +
    (if control { ",id=port-" + name } else { "" }),
  ])
}

///|
/// For a read-only disk without a custom seed, a non-default pool proves the guest
/// read the mounted settings rather than falling back to its defaults.
pub async fn state_disk(
  args : Array[String],
  dir : String,
  ro~ : Bool = false,
  reuse~ : Bool = false,
  seeded~ : Bool = false,
) -> Unit {
  let disk = dir + "/state.img"
  let mk = ["-q", "-F"]
  if seeded {
    mk.append(["-d", dir + "/seed"])
  } else if ro {
    let seed = dir + "/seed"
    @fs.mkdir(seed)
    @fs.write_text(
      seed + "/settings",
      (
        #|{"wan_mode":"Static","wan":"192.0.2.2","wan_prefix":24,"gateway":"192.0.2.1","resolver":"192.0.2.1","lan":"10.42.0.1","lan_prefix":24,"first":"10.42.0.100","last":"10.42.0.141","allow_http":true}
      ),
    )
    mk.append(["-d", seed])
  }
  mk.append([disk, "24M"])
  if !reuse {
    ignore(@process.run("mkfs.ext4", mk, accepted_exit_code=c => c == 0))
  }
  args.append([
    "-drive",
    "file=" +
    disk +
    ",format=raw,if=none,id=state" +
    (if ro { ",readonly=on" } else { "" }),
    "-device",
    "virtio-blk-device,drive=state",
  ])
}

///|
pub fn router_cpus() -> String raise {
  let cpus = @env.get_env_var("OPENLEPUS_ROUTER_CPUS").unwrap_or("1")
  guard cpus is ("1" | "2" | "3" | "4") else {
    fail("OPENLEPUS_ROUTER_CPUS must be 1–4")
  }
  cpus
}
