///|
let mib = 1048576

///|
fn le(data : Bytes, i : Int32, n~ : Int32 = 4) -> Int64 {
  let mut count = 0L
  for k in 0..<n {
    count = count * 256L + data[i + n - 1 - k].to_int64()
  }
  count
}

///|
fn be(data : Bytes, i : Int32) -> Int32 {
  @lab.u16(data, i) * 65536 + @lab.u16(data, i + 2)
}

///|
async fn inspect(cmd : String, args : Array[String]) -> String {
  @process.run(
    cmd,
    args,
    extra_env={ "LC_ALL": "C" },
    stdout=Collect,
    stderr=Collect,
    accepted_exit_code=c => c == 0,
  ).stdout_text()
}

///|
async fn gpt(path : String, size : Int64) -> Bytes {
  assert_true(
    inspect("sgdisk", ["--verify", path]).contains("No problems found"),
  )
  let file = @fs.open(path, mode=ReadOnly)
  defer file.close()
  assert_eq(file.size(), size)
  let last = size / 512L - 1L
  async fn read(n : Int64, sectors : Int32) -> Bytes {
    file.at(n * 512L).read_exactly(sectors * 512)
  }
  let mbr = read(0L, 1)
  assert_true(
    mbr[:446] == Bytes::make(446, 0)[:] &&
    mbr[450] == 238 &&
    le(mbr, 454) == 1L &&
    le(mbr, 458) == last,
  )
  assert_true(
    mbr[462:510] == Bytes::make(48, 0)[:] && mbr[510:] == b"\x55\xaa"[:],
  )
  for (pos, other, table) in [(1L, last, 2L), (last, 1L, last - 32L)] {
    let h = read(pos, 1)
    assert_true(
      h[:8] == b"EFI PART"[:] &&
      le(h, 12) == 92L &&
      h[92:] == Bytes::make(420, 0)[:],
    )
    for (offset, expected) in [(24, pos), (32, other), (72, table)] {
      assert_eq(le(h, offset, n=8), expected)
    }
    assert_true(le(h, 80) == 128L && le(h, 84) == 128L)
  }
  let entries = read(2L, 32)
  assert_true(entries == read(last - 32L, 32))
  let extents = [
    (34, 8191),
    (8192, 9215),
    (9216, 13311),
    (13312, 21503),
    (24576, 90111),
    (90112, 131071),
  ]
  extents.append([(131072, 163839), (163840, 229375), (229376, 262143)])
  for i, pair in extents {
    assert_eq(le(entries, i * 128 + 32, n=8), pair.0.to_int64())
    assert_eq(le(entries, i * 128 + 40, n=8), pair.1.to_int64())
  }
  let used = extents.length() * 128
  assert_true(entries[used:] == Bytes::make(entries.length() - used, 0)[:])
  entries
}

///|
/// Start from the original template each time so a previous relocation
/// cannot mask a bad backup header. Include the state volume in the comparison.
async fn check_relocation(target : String, bytes : Int64) -> Unit {
  card(target, dir => {
    let path = dir + "/sd.img"
    let entries = gpt(path, 240L * 1048576L)
    ignore(run("truncate", ["-s", bytes.to_string(), path]))
    ignore(run("sgdisk", ["--move-second-header", path]))
    assert_true(gpt(path, bytes) == entries)
    let first = 34
    let end = 262144
    ignore(
      run("cmp", [
        "-i",
        (first * 512).to_string(),
        "-n",
        ((end - first) * 512).to_string(),
        @lab.artifact("bpi-r3/" + target + "-disk/sd.img"),
        path,
      ]),
    )
  })
}

///|
async fn check_ext4(path : String) -> Unit {
  ignore(inspect("e2fsck", ["-fn", path]))
  let info = inspect("dumpe2fs", [path]).split("\n").to_array()
  let mut size = 0
  let mut expected = 0
  let mut groups = 0
  for line in info {
    if line.strip_prefix("Block size:") is Some(value) {
      size = @string.parse_int(value.trim())
    }
    if line.strip_prefix("Free blocks:") is Some(value) {
      expected = @string.parse_int(value.trim())
    }
    if line.has_prefix("Group ") && line[6] is ('0'..<='9') {
      groups += 1
      assert_true(
        line.contains("ITABLE_ZEROED"),
        msg="deferred inode initialization",
      )
    }
  }
  assert_true(size >= 1024 && expected > 0 && groups > 0)
  let image = @fs.read_binary(path)
  let mut blocks = 0
  let mut previous = -1
  for line in info {
    if line.strip_prefix("  Free blocks: ") is Some(list) {
      for part in list.split(", ") {
        let nums = part.split("-").to_array()
        let start = @string.parse_int(nums[0])
        let end = @string.parse_int(nums[nums.length() - 1])
        assert_true(
          start > previous && end >= start && end < image.length() / size,
        )
        let n = end - start + 1
        assert_true(
          image[start * size:(end + 1) * size] == Bytes::make(n * size, 0)[:],
          msg="nonzero free block",
        )
        blocks += n
        previous = end
      }
    }
  }
  assert_eq(blocks, expected)
}

///|
async fn fresh_state(dir : String, path : String) -> Unit {
  let info = inspect("sgdisk", ["-i", "8", path])
  assert_true(info.contains("Partition name: 'state'"))
  fn sector(prefix : String) -> Int32 raise {
    for line in info.split("\n") {
      if line.strip_prefix(prefix) is Some(rest) {
        return @string.parse_int(rest.split(" ").to_array()[0])
      }
    }
    fail("missing state extent")
  }
  let first = sector("First sector: ")
  assert_true(first > 0 && sector("Last sector: ") - first == 65535)
  let file = dir + "/state.ext4"
  @fs.write_binary(file, region(path, first * 512, 32 * mib))
  check_ext4(file)
  async fn entries(folder : String) -> Array[String] {
    let list = []
    for
      row in inspect("debugfs", ["-R", "ls -p " + folder, file])
      .trim()
      .split("\n") {
      guard row.split("/").to_array() is ["", inode, mode, uid, gid, name, ..] else {
        fail("bad directory record")
      }
      if inode != "0" && name != "." && name != ".." {
        assert_true(uid == "0" && gid == "0")
        list.push(mode.to_owned() + "/" + name.to_owned())
      }
    }
    list
  }
  let root = entries("/")
  assert_true(
    root.length() == 2 &&
    root.contains("100600/identity") &&
    root.contains("040700/lost+found"),
  )
  assert_true(entries("/lost+found").is_empty())
  assert_true(
    inspect("debugfs", ["-R", "cat /identity", file]) ==
    "OpenLepus TF fresh v1\n",
  )
}
