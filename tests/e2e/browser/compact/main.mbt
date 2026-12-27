///|
/// The isolated client supplies its own resolver, DHCP lease and trust store.
async fn main {
  let browser = @pw.Engine::Chromium.driver().launch(channel="chrome")
  defer @async.protect_from_cancel(() => browser.close())
  let page = browser.new_page()
  let zh = @env.get_env_var("OPENLEPUS_LOCALE") == Some("zh-CN")
  ignore(
    page.goto(
      if zh {
        "https://rescue.local/"
      } else {
        "https://rescue.local/en"
      },
    ),
  )
  page.locator("#install:enabled").wait_for()
  page
  .locator("#bundle")
  .set_input_files(@env.get_env_var("OPENLEPUS_PACKAGE").unwrap())
  page.locator("#image-info", has_text="BPI-R3").wait_for()
  page
  .locator("#approval")
  .fill(@env.get_env_var("OPENLEPUS_APPROVAL").unwrap())
  page.locator("#approve").check()
  page.locator("#install:enabled").click()
  println("Started Compact installation")
  if @env.get_env_var("OPENLEPUS_WRITE_FAULT") == Some("1") {
    page.locator("#activity[data-state=update_failed]").wait_for(timeout=140000)
    return
  }
  page.locator("#write-progress:visible").wait_for(timeout=90000)
  page
  .locator(
    "#update-result",
    has_text=if zh { "安装完成" } else { "Installed" },
  )
  .wait_for(timeout=140000)
  println("Installed")
  page.wait_for_url("https://router.local/", timeout=140000)
  page.locator("#wired-toggle").wait_for()
  assert_eq(page.url(), "https://router.local/")
  println("Router dashboard ready")
}
