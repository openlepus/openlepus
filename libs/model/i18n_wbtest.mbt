///|
test "language preferences are request-local" {
  assert_eq(negotiate("en-GB, zh;q=0.1"), En)
  assert_eq(negotiate("zh-CN; q=0.2, EN-US;q=0.9"), En)
  assert_eq(negotiate("zh-Hans, en"), ZhCN)
  assert_eq(negotiate("en;q=0, de"), ZhCN)
  assert_eq(negotiate("en;q=bogus"), ZhCN)
  assert_eq(negotiate("fr-FR"), ZhCN)
  assert_eq(negotiate("zh", cookie="a=b; openlepus_lang=en"), En)
  assert_eq(negotiate("en", cookie="openlepus_lang=zh-CN"), ZhCN)
  assert_eq(negotiate("en", cookie="openlepus_lang=invalid"), En)
  assert_eq(negotiate(""), ZhCN)
}

///|
fn placeholders(template : String) -> Array[String] raise {
  let names = []
  let mut rest = template[:]
  while rest.before("{") is Some(prefix) {
    assert_false(prefix.contains("}"))
    rest = rest.after("{").unwrap()
    guard rest.before("}") is Some(name) &&
      !name.is_empty() &&
      !name.contains("{") else {
      fail(template)
    }
    names.push(name.to_owned())
    rest = rest.after("}").unwrap()
  }
  assert_false(rest.contains("}"))
  names.sort()
  names
}

///|
test "each catalog entry has two translations with identical named parameters" {
  for key, pair in catalog {
    let (zh, en) = pair
    if zh.trim().is_empty() ||
      en.trim().is_empty() ||
      placeholders(zh) != placeholders(en) {
      fail(key)
    }
  }
  assert_eq(Locale::En.text("missing"), "暂无提示信息")
  assert_eq(
    Locale::En.text("switching", params={
      "address": "{seconds}",
      "seconds": "30",
    }),
    "Switching to {seconds}. Confirm within 30 seconds.",
  )
  assert_eq(
    Locale::ZhCN.text("switching", params={
      "address": "10.42.0.1",
      "seconds": "30",
    }),
    "正在切换至 10.42.0.1，请在 30 秒内确认",
  )
}
