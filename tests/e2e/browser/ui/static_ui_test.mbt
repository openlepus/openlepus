///|
async test "static switch templates bind live counters without replacing form drafts" {
  let browser = @pw.driver().chromium().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  let root = @env.get_env_var("OPENLEPUS_ROOT").unwrap_or(
    @env.current_dir().unwrap() + "/../../..",
  )
  let out = @env.get_env_var("OPENLEPUS_BUILD_DIR").unwrap_or("_build")
  let build = if out.has_prefix("/") { out } else { root + "/" + out }
  for lang in ["zh", "en"] {
    let page = browser.new_page()
    page.set_default_timeout(5000)
    let errors = []
    ignore(page.on_page_error(e => errors.push(e)))
    let mut tick = 0
    ignore(
      page.route(
        "**/*",
        route => {
          let path = @js.new(@js.global_this()["URL"], [
            @js.any(route.request().url()),
          ])["pathname"].to_string()
          match path {
            "/" => route.fulfill_full(path=build + "/switch.html")
            "/switch.wasm" =>
              route.fulfill_full(
                path=build +
                  "/wasm-gc/release/build/openlepus/dashboard/switch/switch.wasm",
              )
            "/symbol.svg" =>
              route.fulfill_full(path=root + "/assets/brand/symbol.svg")
            "/switch" => {
              assert_eq(route.request().http_method(), "GET")
              let data = Array::make(5860, b'\x00')
              data[5] = b'\x02'
              data[7] = b'\x01'
              tick += 1
              data[35] = tick.to_byte()
              route.fulfill_full(body=Buffer(Bytes::from_array(data)))
            }
            _ => route.abort()
          }
        },
        on_error=e => errors.push(e),
      ),
    )
    ignore(page.goto("http://127.0.0.1/?lang=" + lang))
    page.locator("#traffic tr:first-child td:first-of-type").wait_for()
    assert_eq(
      page.locator("h1").inner_text(),
      if lang == "zh" {
        "交换机"
      } else {
        "Switch"
      },
    )
    assert_eq(page.locator("#traffic tr").count(), 5)
    assert_eq(page.locator("#matrix [data-mode=U]").count(), 1)
    page.locator("#pvid").fill("77")
    let before = tick
    page
    .locator("#traffic tr:first-child td:first-of-type")
    .filter(has_text=(before + 1).to_string())
    .wait_for()
    assert_eq(page.locator("#pvid").input_value(), "77")
    assert_eq(page.locator("[style]").count(), 0)
    page.locator("#socket2").click()
    assert_eq(page.locator("#port-number").inner_text(), "2")
    assert_eq(errors, [])
    page.close()
  }
}
