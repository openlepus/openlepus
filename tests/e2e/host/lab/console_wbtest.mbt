///|
async test "early serial EOF identifies the missing boot marker" {
  @async.with_task_group(group => {
    let machine = launch(group, "cat", ["/dev/null"])
    defer @async.protect_from_cancel(() => machine.stop())
    let lines : @aqueue.Queue[String] = @aqueue.Queue(kind=DiscardOldest(2))
    lines.put("firmware")
    lines.close()
    let console : Console = { machine, lines, }
    assert_eq(console.until("^firmware$"), "firmware")
    let detail = console.until("listening") catch { err => err.to_string() }
    assert_true(detail.contains("guest serial EOF before listening"))
  })
}
