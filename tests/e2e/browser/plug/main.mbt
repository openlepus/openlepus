///|
/// Run only against the isolated OpenETH SETUP guest. Verify the simulated
/// relay before issuing commands, including when both stream slots are full.
async fn main {
  let port = @string.parse_int(
    @env.get_env_var("OPENLEPUS_PLUG_PORT").unwrap_or("18184"),
  )
  guard port > 0 && port <= 65535 else { fail("invalid guest port") }
  let url = "http://127.0.0.1:\{port}/"
  let browser = @runner.dashboard_browser()
  defer @async.protect_from_cancel(() => browser.close())
  let errors = []
  let replies = []
  async fn open(state : String) -> @pw.Page {
    let page = browser.new_page()
    page.set_default_timeout(20000)
    ignore(page.on_page_error(e => errors.push(e)))
    ignore(
      page.on_response(r => {
        if r.url() == url + "events?dashboard" {
          replies.push(r.status())
        }
      }),
    )
    ignore(page.goto(url))
    page.locator("#status[data-state=\{state}]").wait_for()
    page
  }
  let a = open("fresh")
  let hardware = a.request().get(url + "hardware", timeout=4000).json().json()
  guard hardware is { "guest": true, "profile": 1, "guarded": 0, .. } else {
    fail("expected a simulated SETUP guest")
  }
  let b = open("fresh")
  let c = open("stale")
  assert_true(replies is [200, 200, 503, ..])
  let on = "#toggle:enabled[aria-checked=true]"
  let off = "#toggle:enabled[aria-checked=false]"
  a.click(off)
  b.locator(on).wait_for()
  a.click("#lease-details summary")
  a.click("#cycle")
  b.locator(off).wait_for()
  b.locator(on).wait_for()
  a.close()
  c.locator("#status[data-state=fresh]").wait_for()
  c.click(on)
  b.locator(off).wait_for()
  assert_true(errors.is_empty())
  println(
    "Both subscribers received the simulated cycle and the waiting page recovered.",
  )
}
