///|
fn fixed(value : Double, digits : Int32) -> String {
  @js.any(value)._call("toFixed", [@js.any(digits)]).cast()
}

///|
fn decimal(value : Double) -> String {
  fixed(value, 1)
}

///|
fn reading(value : Double, digits : Int32) -> String {
  fixed(value / 1000.0, digits)
}

///|
fn local_time() -> String {
  @browser.format_time(@browser.now())
}

///|
fn chinese() -> Bool {
  @browser.load_local("lang", @browser.preferred_language()).has_prefix("zh")
}

///|
fn preferences(change : () -> Unit) -> Unit {
  let theme = @browser.by_id("theme")
  let root = @browser.select("html")
  fn apply(value : String) {
    root.set_attr("data-theme", value)
    theme.set_attr("aria-pressed", (value == "dark").to_string())
  }
  apply(
    @browser.load_local(
      "theme",
      if @browser.matches_media("(prefers-color-scheme:dark)") {
        "dark"
      } else {
        "light"
      },
    ),
  )
  theme.listen("click", _ => {
    let next = if root.attr("data-theme") == "dark" { "light" } else { "dark" }
    ignore(@browser.save_local("theme", next))
    apply(next)
  })
  |> ignore
  @browser.by_id("language").listen("click", _ => change()) |> ignore
}

///|
fn titles(traffic : String, platform : String) -> Unit {
  @js.any(@browser.by_id("traffic-title"))["lastChild"]["textContent"] = @js.any(
    traffic,
  )
  @browser.select(".system-info>p").set_text(platform)
}
