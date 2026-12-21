///|
async test "device disk observations disclose only a code and distinguish access failures" {
  for media in @rescue.Media::all() {
    let result = media_sample(En, () => media)
    assert_eq(result.head.status, 200)
    assert_eq(@utf8.decode(result.body[:]), media.code())
  }
  for lang in [@ui.Locale::ZhCN, En] {
    let denied = media_sample(lang, () => raise @media_probe.Denied)
    assert_eq(denied.head.status, 403)
    assert_eq(@utf8.decode(denied.body[:]), lang.text(DiskDenied))
    let failed = media_sample(lang, () => fail("private disk error"))
    assert_eq(failed.head.status, 503)
    assert_eq(@utf8.decode(failed.body[:]), lang.text(DiskUnavailable))
  }
}
