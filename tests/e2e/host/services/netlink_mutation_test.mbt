///|
async test "typed netlink writes and observes an isolated ARM64 guest interface" {
  @async.with_timeout(45000, () => {
    let dir = @fs.tmpdir(prefix="netlink-")
    defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
    let list = dir + "/files"
    let archive = dir + "/boot.cpio"
    @fs.write_text(
      list,
      [
        "dir /dev 0755 0 0",
        "nod /dev/console 0600 0 0 c 5 1",
        "dir /proc 0755 0 0",
        "file /init " + @lab.artifact("aarch64/netlink-fixture") + " 0755 0 0",
        "",
      ].join("\n"),
    )
    @async.with_timeout(10000, () => {
      ignore(
        @process.run(
          @lab.artifact("kernel/out/usr/gen_init_cpio"),
          ["-o", archive, list],
          accepted_exit_code=c => c == 0,
        ),
      )
    })
    @async.with_task_group(group => {
      let vm = @lab.console(group, [
        "-machine",
        "virt,accel=tcg",
        "-cpu",
        "cortex-a57",
        "-m",
        "256M",
        "-smp",
        "1",
        "-nodefaults",
        "-no-user-config",
        "-display",
        "none",
        "-monitor",
        "none",
        "-serial",
        "stdio",
        "-no-reboot",
        "-kernel",
        @lab.artifact("kernel/out/arch/arm64/boot/Image"),
        "-initrd",
        archive,
        "-append",
        "console=ttyAMA0 rdinit=/init OPENLEPUS_NETLINK_FIXTURE=1",
        "-netdev",
        "user,id=isolated,restrict=on",
        "-device",
        "virtio-net-device,netdev=isolated",
        "-netdev",
        "user,id=other,restrict=on",
        "-device",
        "virtio-net-device,netdev=other",
      ])
      defer @async.protect_from_cancel(() => vm.machine.stop())
      ignore(vm.until("NETLINK MUTATION: PASS", timeout=30000))
    })
  })
}
