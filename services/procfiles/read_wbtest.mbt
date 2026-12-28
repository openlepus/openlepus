///|
async test "native read rejects symlink leaf and parent escapes" {
  let root = @fs.tmpdir(prefix="diagnostic-files")
  defer @fs.remove(root, recursive=true)
  @fs.write_text(root + "/source", "known text")
  @fs.symlink(target=root + "/source", root + "/link")
  @fs.symlink(target=root, root + "/parent")
  let out = Bytes::make(64, 0)
  for path in [root + "/link", root + "/parent/source", root + "/absent"] {
    assert_true(read_file(@utf8.encode(path + "\u0000"), out, out.length()) < 0)
  }
  assert_eq(
    read_file(@utf8.encode(root + "/source\u0000"), out, out.length()),
    10,
  )
  assert_eq(@utf8.decode(out[:10]), "known text")
  assert_true(read_file(@utf8.encode(root + "\u0000"), out, out.length()) < 0)
}

///|
test "failed and oversized file reads never publish partial bytes" {
  let out = Bytes::make(65537, 97)
  assert_true(reading(Memory, out, 65536) is Content(s) && s.length() == 65536)
  assert_true(reading(Memory, out, 65537) is Oversized)
  assert_true(reading(Memory, out, -2) is Missing)
  assert_true(reading(Memory, out, -13) is Denied)
  assert_true(reading(Memory, out, -1) is Denied)
  assert_true(reading(Memory, out, -4) is Unavailable)
  assert_true(reading(Memory, out, 0) is Content(""))
}

///|
async test "directory reads refuse symlinks and report overflow only after the 256th name" {
  let root = @fs.tmpdir(prefix="proc-list")
  defer @fs.remove(root, recursive=true)
  let dir = root + "/entries"
  @fs.mkdir(dir)
  @fs.symlink(target=dir, root + "/link")
  let out = Bytes::make(65537, 0)
  let path = @utf8.encode(dir + "\u0000")
  assert_true(
    list_directory(@utf8.encode(root + "/link\u0000"), out, out.length()) < 0,
  )
  for i in 0..<256 {
    @fs.write_text(dir + "/file-\{i}", "")
  }
  let exact = list_directory(path, out, out.length())
  assert_true(
    reading(Directory, out, exact) is Content(s) && s.split("\n").count() == 256,
  )
  @fs.write_text(dir + "/one-more", "")
  let limited = list_directory(path, out, out.length())
  assert_true(
    reading(Directory, out, limited) is Limited(s) &&
    s.split("\n").count() == 256,
  )
}

///|
async test "embedded newlines cannot create extra diagnostic entries" {
  let dir = @fs.tmpdir(prefix="proc-newline")
  defer @fs.remove(dir, recursive=true)
  @fs.write_text(dir + "/one\ntwo", "")
  let out = Bytes::make(64, 0)
  let n = list_directory(@utf8.encode(dir + "\u0000"), out, out.length())
  assert_true(reading(Directory, out, n) is Oversized)
}
