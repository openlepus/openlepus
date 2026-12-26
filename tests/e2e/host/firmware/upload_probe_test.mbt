///|
async test "Rescue reads the upload response without another animation frame" {
  @lab.build_probe()
  @async.with_task_group(group => {
    @lab.run_browser(
      group,
      [
        "run", "routing", "--target", "js", "--deny-warn", "--", "efi-probe", "0",
        "10000",
      ],
      {},
      (_, _) => fail("unexpected control request"),
    )
  })
}
