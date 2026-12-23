///|
/// Capture the first matching DOM mutation, including any incorrect row
/// that a later dashboard update might overwrite.
fn install_lease_watch(window : @js.Any) -> Unit {
  window["leaseDraft"] = @js.from_fn1(fn(draft : String) {
    let field = window["document"]._call("getElementById", [
      @js.any("set-first"),
    ])
    field["value"] = @js.any(draft)
    true
  })
  window["watchLease"] = @js.from_fn2(fn(mac : String, present : Bool) {
    let doc = window["document"]
    let list = doc._call("getElementById", [@js.any("leases")])
    fn find() -> @js.Any? {
      let rows : FixedArray[@js.Any] = window["Array"]
        ._call("from", [list["children"]])
        .cast()
      for row in rows {
        let cell = row["children"]["2"]
        if !@js.is_undefined(cell) && cell["textContent"].to_string() == mac {
          return Some(row)
        }
      }
      None
    }
    if (find() is Some(_)) == present {
      return false
    }
    let result : @js.PromiseResolvers[@js.Any] = @js.Promise::withResolvers()
    window["nextLease"] = @js.any(result.promise)
    let mut timer = @js.null()
    let capture = @js.from_fn2(fn(_records : @js.Any, observer : @js.Any) {
      let row = find()
      if (row is Some(_)) == present {
        ignore(window._call("clearTimeout", [timer]))
        ignore(observer._call("disconnect", []))
        match row {
          Some(r) => {
            let cells = r["children"]
            let values : FixedArray[@js.Any] = [
              cells["0"]["textContent"],
              cells["1"]["textContent"],
            ]
            (result.resolve)(@js.any(values))
          }
          None => (result.resolve)(@js.any(true))
        }
      }
    })
    let observer = @js.new(window["MutationObserver"], [capture])
    timer = window._call("setTimeout", [
      @js.from_fn0(() => {
        ignore(observer._call("disconnect", []))
        (result.resolve)(@js.any(false))
      }),
      @js.any(8000),
    ])
    ignore(
      observer._call("observe", [
        list,
        @js.json_parse(
          "{\"subtree\":true,\"childList\":true,\"characterData\":true}",
        ),
      ]),
    )
    true
  })
}
