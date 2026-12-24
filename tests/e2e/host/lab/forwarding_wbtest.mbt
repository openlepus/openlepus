///|
test "forward discovery selects a loopback TCP mapping by backend and guest port" {
  let table =
    #|Hub -1 (wan):
    #| Protocol[State] FD Source Address Port Dest. Address Port RecvQ SendQ
    #| TCP[HOST_FORWARD] 8 127.0.0.1 40001 192.0.2.2 443 0 0
    #|Hub -1 (lan):
    #| TCP[HOST_FORWARD] 9 127.0.0.1 40002 10.0.2.15 80 0 0
    #| TCP[ESTABLISHED] 10 127.0.0.1 40003 10.0.2.15 80 0 0
    #| UDP[HOST_FORWARD] 11 127.0.0.1 40004 10.0.2.15 80 0 0
    #| TCP[HOST_FORWARD] 12 127.0.0.1 40005 10.0.2.15 443 0 0
  assert_eq(forwarded_port(table, "lan", 80), "40002")
  assert_eq(forwarded_port(table, "lan", 443), "40005")
  assert_eq(forwarded_port(table, "wan", 443), "40001")
  ignore(@test.expect_error(() => forwarded_port(table, "other", 80)))
  ignore(@test.expect_error(() => forwarded_port(table, "wan", 80)))
}

///|
test "forward discovery rejects public binds, invalid ports and ambiguous mappings" {
  for
    row in [
      "TCP[HOST_FORWARD] 8 0.0.0.0 40001 10.0.2.15 80 0 0", "TCP[HOST_FORWARD] 8 127.0.0.1 0 10.0.2.15 80 0 0",
      "TCP[HOST_FORWARD] 8 127.0.0.1 65536 10.0.2.15 80 0 0", "TCP[HOST_FORWARD] 8 127.0.0.1 invalid 10.0.2.15 80 0 0",
      "TCP[HOST_FORWARD] 8 127.0.0.1 40001 10.0.2.15 80 0 0\n TCP[HOST_FORWARD] 9 127.0.0.1 40002 10.0.2.15 80 0 0",
    ] {
    ignore(
      @test.expect_error(() => {
        forwarded_port("Hub -1 (lan):\n" + row, "lan", 80)
      }),
    )
  }
  assert_eq(
    forwarded_port(
      "Hub -1 (lan):\r\n TCP[HOST_FORWARD]\t8\t127.0.0.1\t40001\t10.0.2.15\t80\t0\t0\r\n",
      "lan", 80,
    ),
    "40001",
  )
}
