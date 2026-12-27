///|
let state : Ref[@browser.Buffer] = Ref(@browser.buffer(0))

///|
let online : Ref[Bool] = Ref(false)

///|
let busy : Ref[Bool] = Ref(false)

///|
let work : @browser.Scope = @browser.Scope::new()

///|
let chinese : Ref[Bool] = Ref(false)

///|
fn language() -> Bool {
  chinese.val
}

///|
fn read(offset : Int32) -> Int32 {
  state.val.byte(offset) * 256 + state.val.byte(offset + 1)
}

///|
fn number(offset : Int32) -> String {
  let mut counter = 0UL
  for i in 0..<8 {
    counter = counter * 256UL + state.val.byte(offset + i).to_uint64()
  }
  counter.to_string()
}

///|
fn mac(offset : Int32) -> String {
  Array::makei(6, i => {
    let b = state.val.byte(offset + i)
    (if b < 16 { "0" } else { "" }) + b.to_string(radix=16)
  }).join(":")
}

///|
fn text(id : String, value : String) -> Unit {
  @browser.by_id(id).set_text(value)
}

///|
fn input(id : String) -> String {
  let n = @browser.by_id(id)
  if n.attr("type") == "checkbox" {
    if n.checked() {
      "1"
    } else {
      "0"
    }
  } else {
    n.value()
  }
}

///|
fn value(id : String, data : String) -> Unit {
  let n = @browser.by_id(id)
  if n.attr("type") == "checkbox" {
    n.set_checked(data != "0")
  } else {
    n.set_value(data)
  }
}

///|
fn mark(index : Int32) -> Unit {
  @browser.each("[data-port]", n => {
    n.set_attr(
      "aria-pressed",
      (n.attr("data-port") == index.to_string()).to_string(),
    )
  })
}

///|
fn socket(id : String, on : Bool, label : String) -> Unit {
  let n = @browser.by_id(id)
  n.find(".jack").toggle("up", on)
  n.find("small").set_text(label)
}

///|
fn table(id : String, rows : Array[Array[String]], empty : String) -> Unit {
  let body = @browser.by_id(id)
  let blank = rows.is_empty() && empty != ""
  if body.has_attr("data-empty") != blank {
    body.clear()
    body.toggle_attr("data-empty", blank)
  }
  let values = if blank { [[empty]] } else { rows }
  let proto = @browser.by_id(
    if blank {
      "empty-row"
    } else if id == "matrix" {
      "matrix-row"
    } else if id == "traffic" {
      "wide-row"
    } else {
      "short-row"
    },
  )
  body.trim(values.length())
  for i, cells in values {
    if i == body.length() {
      body.append(proto.clone_template())
    }
    let row = body.child(i)
    for j, v in cells {
      let cell = row.child(j)
      let target = if cell.length() > 0 { cell.child(0) } else { cell }
      target.set_text(v)
      if id == "matrix" && j > 0 {
        target.set_attr("data-mode", v)
      }
    }
  }
}

///|
fn disable(selector : String, flag : Bool) -> Unit {
  @browser.each(selector, node => node.toggle_attr("disabled", flag))
}

///|
fn sync_mode() -> Unit {
  let auto = input("autoip") == "1"
  @browser.by_id("autoip").parent().toggle_attr("hidden", input("scope") != "0")
  if auto {
    value("dhcp", "0")
  }
  disable("#dhcp,#lanip", auto)
}

///|
fn request(body : @browser.Buffer?) -> Unit {
  guard !busy.val else { return }
  busy.val = true
  work.clear()
  disable("#save,#confirm,#cancel", true)
  let post = body is Some(_)
  if post {
    @browser.by_id("editor").toggle_attr("inert", true)
  }
  let req = @browser.request(if post { "POST" } else { "GET" }, "/switch")
  req.header("X-OpenLepus", "switch")
  work.keep(
    req.binary(body.unwrap_or(@browser.buffer(0)), 4000, 5860, (code, data) => {
      online.val = code >= 200 && code < 300 && data.size() == 5860
      if online.val {
        state.val = data
        update(if post { 201 } else { 200 })
      } else {
        update(if code == 409 { 409 } else { 500 })
      }
      busy.val = false
      @browser.by_id("health").toggle_attr("data-live", online.val)
      let pending = state.val.size() > 0 && read(24) != 0
      @browser.by_id("trial").toggle("active", pending)
      if post && online.val && pending && read(152) >= 6 {
        @browser.by_id("trial").center()
      }
      disable("#confirm,#cancel", !online.val || !pending)
      if pending &&
        read(152) == 6 &&
        (state.val.byte(964) & 4) != 0 &&
        state.val.byte(983) == 0 {
        disable("#confirm", true)
      }
      @browser.by_id("editor").toggle_attr("inert", pending)
      @browser.by_id("netform").toggle_attr("inert", !online.val || pending)
      disable("#scope,[data-port],#save,#reset", !online.val || pending)
      work.keep(@browser.timer(1000, () => request(None)))
    }),
  )
}

///|
fn send(
  revision : Int32,
  port : Int32,
  flags : Int32,
  pvid : Int32,
  tags : Array[Int32],
) -> Unit {
  let data = @browser.buffer(if port >= 6 { 28 } else { 24 })
  fn word(i : Int32, v : Int32) {
    data.set_byte(i, v >> 8)
    data.set_byte(i + 1, v)
  }
  word(0, revision >> 16)
  word(2, revision)
  data.set_byte(4, port)
  data.set_byte(5, flags)
  word(6, pvid)
  for i, tag in tags {
    word(8 + 2 * i, tag)
  }
  request(Some(data))
}

///|
fn mount(
  select : (Int32) -> Unit,
  submit : () -> Unit,
  finish : (Int32) -> Unit,
  network : (Int32) -> Unit,
) -> Unit {
  let lang = @browser.query("lang")
  chinese.val = (if lang == "" { @browser.preferred_language() } else { lang }).has_prefix(
    "zh",
  )
  @browser.set_language(if language() { "zh-CN" } else { "en" }, "ltr")
  @browser.by_id("app").mount(
    @browser.by_id(if language() { "zh" } else { "en" }),
  )
  fn on(id : String, kind : String, action : () -> Unit) {
    ignore(
      @browser.by_id(id).listen(kind, event => {
        if kind == "submit" {
          event.prevent()
        }
        action()
      }),
    )
  }
  on("scope", "change", () => {
    network(2 + (@string.parse_int(input("scope")) catch { _ => 0 }))
  })
  on("netform", "input", () => text("netnote", ""))
  on("netform", "change", sync_mode)
  on("netreset", "click", () => if online.val && !busy.val { network(0) })
  on("netform", "submit", () => if online.val && !busy.val { network(1) })
  on("confirm", "click", () => if online.val && !busy.val { finish(1) })
  on("cancel", "click", () => if online.val && !busy.val { finish(2) })
  @browser.each("[data-port]", n => {
    ignore(
      n.listen("click", _ => {
        if !@browser.by_id("editor").has_attr("inert") {
          select(vid(n.attr("data-port")))
        }
      }),
    )
  })
  on("reset", "click", () => select(editor.port))
  on("editor", "input", () => text("note", ""))
  on("editor", "submit", () => if online.val && !busy.val { submit() })
  request(None)
}
