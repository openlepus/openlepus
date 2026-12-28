///|
async fn media_probe(
  kind : String,
  interactive : Bool,
  full : Bool,
  expected : String,
) -> Unit {
  @lab.isolated(topology=Single, timeout=180000, (_, dir) => {
    let disk = dir + "/disk.img"
    media_disk(disk, kind)
    let list = dir + "/list"
    @fs.write_text(
      list,
      "dir /dev 0755 0 0\nnod /dev/console 0600 0 0 c 5 1\nnod /dev/null 0666 0 0 c 1 3\nfile /init " +
      @lab.artifact("aarch64/media-probe-init") +
      " 0755 0 0\n",
    )
    let init = dir + "/init.cpio"
    @fs.write_binary(
      init,
      @process.run(
        @lab.artifact("kernel/out/usr/gen_init_cpio"),
        ["-t", "0", "-"],
        stdin=FromFile(list),
        stdout=Collect,
        accepted_exit_code=c => c == 0,
      ).stdout_binary(),
    )
    let args = [
      "-machine",
      "virt,acpi=off",
      "-cpu",
      "cortex-a57",
      "-accel",
      "tcg",
      "-m",
      "512",
      "-nodefaults",
      "-no-user-config",
      "-display",
      "none",
      "-serial",
      "stdio",
      "-monitor",
      "none",
      "-no-reboot",
      "-kernel",
      @lab.artifact("kernel/out/arch/arm64/boot/Image"),
      ..@lab.root_disk(@lab.pack_root(dir + "/root.sqfs", [init])),
      "-append",
      "quiet console=ttyAMA0 " +
      @lab.root_args +
      " OPENLEPUS_MEDIA_INTERACTIVE=" +
      (if interactive { "1" } else { "0" }) +
      " OPENLEPUS_MEDIA_FULL=" +
      (if full { "1" } else { "0" }),
      "-drive",
      "if=none,id=disk,file=" + disk + ",format=raw,readonly=on",
      "-device",
      "virtio-blk-device,drive=disk",
    ]
    let result = @process.run("qemu-system-aarch64", args, stdout=Collect, accepted_exit_code=c => {
      c == 0
    })
    let text = @utf8.decode_lossy(result.stdout_binary()).replace_all(
      old="\r",
      new="",
    )
    assert_true(text.contains("MEDIA-PROBE:" + expected + "\n"), msg=text)
    assert_false(
      text.contains("MEDIA-PROBE:fixture-open-failed") ||
      text.contains("Kernel panic"),
    )
  })
}

///|
async test "ARM64 Linux read-only media probe blank unverified" {
  media_probe("blank", false, false, "unverified")
}

///|
async test "ARM64 Linux read-only media probe blank blank" {
  media_probe("blank", false, true, "blank")
}

///|
async test "ARM64 Linux read-only media probe middle unverified" {
  media_probe("middle", false, false, "unverified")
}

///|
async test "ARM64 Linux read-only media probe middle unsupported" {
  media_probe("middle", false, true, "unsupported")
}

///|
async test "ARM64 Linux read-only media probe recognized recognized" {
  media_probe("recognized", false, false, "recognized")
}

///|
async test "ARM64 Linux read-only media probe damaged damaged" {
  media_probe("damaged", false, false, "damaged")
}

///|
async test "ARM64 Linux read-only media probe incomplete incomplete" {
  media_probe("incomplete", true, false, "incomplete")
}

///|
async test "ARM64 Linux read-only media probe small unsupported" {
  media_probe("small", false, false, "unsupported")
}
