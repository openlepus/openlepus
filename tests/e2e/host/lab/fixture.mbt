///|
pub async fn fixture(
  name : String,
  cmd : String,
  net : Array[String],
  action : async (@async.TaskGroup, Console) -> Unit,
) -> Unit {
  @async.with_timeout(45000, () => {
    let dir = @fs.tmpdir(prefix=name + "-")
    defer @async.protect_from_cancel(() => @fs.remove(dir, recursive=true))
    let list = dir + "/files"
    let archive = dir + "/boot.cpio"
    @fs.write_text(
      list,
      [
        "dir /dev 0755 0 0",
        "nod /dev/console 0600 0 0 c 5 1",
        "dir /proc 0755 0 0",
        "file /init " + artifact("aarch64/" + name + "-fixture") + " 0755 0 0",
        "",
      ].join("\n"),
    )
    @async.with_timeout(10000, () => {
      ignore(
        @process.run(
          artifact("kernel/out/usr/gen_init_cpio"),
          ["-o", archive, list],
          accepted_exit_code=c => c == 0,
        ),
      )
    })
    @async.with_task_group(group => {
      let vm = console(
        group,
        [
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
          artifact("kernel/out/arch/arm64/boot/Image"),
          ..root_disk(pack_root(dir + "/root.sqfs", [archive])),
          "-append",
          "console=ttyAMA0 " + root_args + " " + cmd,
          ..net,
        ],
      )
      defer @async.protect_from_cancel(() => vm.machine.stop())
      action(group, vm)
    })
  })
}
