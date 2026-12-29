///|
/// Keep the freshness marker and all WAN fields in the same DOM read.
fn install_observations(window : @js.Any) -> Unit {
  let doc = window["document"]
  fn by_id(name : String) -> @js.Any {
    doc._call("getElementById", [@js.any(name)])
  }
  window["wanMatches"] = @js.from_fn1(fn(expected : FixedArray[String]) {
    let fresh = doc._call("querySelector", [
      @js.any("#status[data-state=fresh]"),
    ])
    if @js.is_null(fresh) {
      return false
    }
    for i, name in ["wan-source", "wan-ip", "gateway-target", "wan-resolver"] {
      if !@js.equal(by_id(name)["textContent"], @js.any(expected[i])) {
        return false
      }
    }
    true
  })
  window["alternateReached"] = @js.from_fn1(fn(n : Double) {
    let node = by_id("dns-wired-alternate-successes")
    if @js.is_null(node) {
      return false
    }
    let total : Double = window["Number"]._invoke([node["textContent"]]).cast()
    total >= n
  })
  window["fieldMatches"] = @js.from_fn2(fn(name : String, value : String) {
    @js.equal(by_id(name)["value"], @js.any(value))
  })
  window["releaseMatches"] = @js.from_fn1(fn(value : String) {
    @js.equal(by_id("release")["textContent"], @js.any(value))
  })
  window["ackCaptured"] = @js.from_fn0(() => {
    !@js.is_undefined(window["ackBody"])
  })
  window["ackWasRead"] = @js.from_fn0(() => {
    @js.equal(window["ackRead"], @js.any(true))
  })
  window["previewHeld"] = @js.from_fn0(() => {
    !@js.is_undefined(window["finishPreview"])
  })
  window["wroteAtLeast"] = @js.from_fn1(fn(threshold : Double) {
    @js.array_from(window["deviceWrites"]).any(v => {
      let n : Double = v.cast()
      n >= threshold
    })
  })
  window["receiptSize"] = @js.from_fn2(fn(url : String, start : Double) {
    let entries = window["performance"]._call("getEntriesByName", [
      @js.any(url),
      @js.any("resource"),
    ])
    for entry in @js.array_from(entries) {
      let time : Double = entry["startTime"].cast()
      if entry["initiatorType"].to_string() == "xmlhttprequest" && time >= start {
        return entry["decodedBodySize"]
      }
    }
    @js.undefined()
  })
  window["uploadProgress"] = @js.from_fn0(() => {
    by_id("upload-progress")["value"]
  })
  window["confirmationDraft"] = @js.from_fn0(() => {
    let sample : FixedArray[@js.Any] = [
      doc["activeElement"]["id"],
      window["scrollY"],
      by_id("approve")["checked"],
    ]
    @js.any(sample)
  })
  window["rescueLayout"] = @js.from_fn0(() => {
    fn rect(selector : String) -> @js.Any {
      doc
      ._call("querySelector", [@js.any(selector)])
      ._call("getBoundingClientRect", [])
    }
    fn number(value : @js.Any) -> Double {
      value.cast()
    }
    let title = number(rect("h1")["left"])
    let confirmation = rect("label:has(#approve)")
    title <= 16.0 &&
    number(confirmation["left"]) == title &&
    number(rect("#install")["height"]) >= 44.0 &&
    number(confirmation["height"]) >= 44.0
  })
}
