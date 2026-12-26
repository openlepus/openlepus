///|
async test "firmware rejects unauthorised or malformed media before writing" {
  with_media(m => {
    let path = m.blank("reject")
    let before = digest(path)
    m.apply([path], m.factory, 0, 1)
    assert_eq(digest(path), before)
    let other = m.dir + "/other.pem"
    ignore(
      @process.run(
        "openssl",
        ["genrsa", "-out", other, "2048"],
        stderr=Collect,
        accepted_exit_code=c => c == 0,
      ),
    )
    let body = m.factory[256:].to_owned()
    let file = m.dir + "/body"
    for
      (offset, data) in [
        (-1, b""),
        (12, b"virt-x64"),
        (20, b"OLI0"),
        (4, little(-1)),
        (8, little(32506368)),
        (512, Bytes::from_array([body[512] ^ 1])),
        (body.length() - 1, Bytes::from_array([body[body.length() - 1] ^ 1])),
      ] {
      @fs.write_binary(file, body)
      if offset >= 0 {
        patch(file, offset, data)
      }
      let sig = run("openssl", [
        "dgst",
        "-sha256",
        "-sign",
        if offset < 0 {
          other
        } else {
          media_file("signing.pem")
        },
        file,
      ])
      m.apply([path], @lab.join_bytes([sig, @fs.read_binary(file)]), 1, 2)
      assert_eq(digest(path), before)
    }
    for
      b in [
        m.factory[:100].to_owned(),
        m.factory[:m.factory.length() - 512].to_owned(),
        @lab.join_bytes([m.factory, Bytes::make(512, 0)]),
      ] {
      m.apply([path], b, 1, 2)
      assert_eq(digest(path), before)
    }
  })
}
