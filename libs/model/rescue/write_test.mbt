///|
test "only a successful final record completes a verified write plan" {
  let plans : Array[(@rescue.Operation, Bool, Array[@rescue.WriteStep])] = [
    (
      Install,
      false,
      [Receipt, Identity, Filesystems, Image, Marker, PartitionTable, Activate],
    ),
    (Install, true, [Identity, Filesystems, Marker, PartitionTable, Activate]),
    (Repair, false, [Image, TrySlot]),
    (Repair, true, [TrySlot]),
  ]
  for (operation, streamed, expected) in plans {
    let mut step = operation.first_write(streamed~)
    for write in expected {
      assert_eq(step, write)
      let failed = operation.after_write(step, streamed~, ok=false)
      assert_eq(failed, Failed)
      for ok in [true, false] {
        assert_eq(operation.after_write(failed, streamed~, ok~), Failed)
      }
      step = operation.after_write(step, streamed~, ok=true)
    }
    assert_eq(step, Complete)
    for ok in [true, false] {
      assert_eq(operation.after_write(step, streamed~, ok~), Complete)
    }
  }
}

///|
test "contiguous image ranges stop exactly at the payload boundary" {
  let block = 131072
  let limit = 48 * 1048576
  for index in 0..<=384 {
    for delta in [-1, 0, 1] {
      let length = index * block + delta
      if length >= 0 && length <= limit {
        let mut offset = 0
        let blocks = (length + block - 1) / block
        for i in 0..<blocks {
          assert_eq(offset, i * block)
          let count = @rescue.block_size(length, offset)
          assert_eq(
            count,
            if i + 1 == blocks {
              length - offset
            } else {
              block
            },
          )
          offset += count
        }
        assert_eq(offset, length)
        assert_eq(@rescue.block_size(length, offset), 0)
      }
    }
  }
}
