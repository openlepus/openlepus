///|
let win : @js.Any = @js.global_this()

///|
let doc : @js.Any = win["document"]

///|
fn one(selector : String) -> @js.Any {
  doc._call("querySelector", [@js.any(selector)])
}

///|
fn many(parent : @js.Any, selector : String) -> Array[@js.Any] {
  @js.array_from(parent._call("querySelectorAll", [@js.any(selector)]))
}

///|
fn rect(node : @js.Any) -> @js.Any {
  node._call("getBoundingClientRect", [])
}

///|
fn value(n : @js.Any) -> Double {
  n.cast()
}

///|
fn fits() -> Bool {
  value(doc["documentElement"]["scrollWidth"]) <= value(win["innerWidth"])
}

///|
fn focused(node : @js.Any) -> Bool {
  @js.equal(doc["activeElement"], node)
}

///|
fn style(node : @js.Any) -> @js.Any {
  win._call("getComputedStyle", [node])
}

///|
fn list(values : Array[@js.Any]) -> @js.Any {
  @js.any(FixedArray::makei(values.length(), i => values[i]))
}

///|
fn bounds(node : @js.Any) -> @js.Any {
  let result = rect(node)._call("toJSON", [])
  result["id"] = node["id"]
  result
}

///|
fn expand(nodes : Array[@js.Any], times : Int32) -> Unit {
  for node in nodes {
    node["textContent"] = @js.any(
      (node["textContent"].to_string() + " ").repeat(times),
    )
  }
}

///|
fn inspect_element(node : @js.Any, op : String) -> @js.Any {
  match op {
    "focused" => @js.any(focused(node))
    "selectMac" | "selectIp" | "rememberDraft" => {
      let (start, end) = match op {
        "selectMac" => (3, 8)
        "selectIp" => (2, 5)
        _ => (2, 6)
      }
      if op == "rememberDraft" {
        win["original"] = node
        win["previous"] = win["emitEvent"]
      }
      node._call("setSelectionRange", [@js.any(start), @js.any(end)])
    }
    "selection" =>
      list([
        @js.any(focused(node)),
        node["selectionStart"],
        node["selectionEnd"],
      ])
    "fillReservations" => {
      for _ in 0..<33 {
        ignore(node._call("click", []))
      }
      @js.null()
    }
    "direction" => style(node)["direction"]
    "scrollActivity" | "scrollHistory" | "rememberRow" => {
      if op == "rememberRow" {
        win["firstRow"] = node._call("querySelector", [@js.any("tbody tr")])
      }
      node["scrollTop"] = @js.any(
        match op {
          "scrollActivity" => 140
          "scrollHistory" => 90
          _ => 60
        },
      )
      node["scrollTop"]
    }
    "scrollTop" | "value" | "isConnected" => node[op]
    "buttonFits" =>
      @js.any(
        value(node["offsetHeight"]) >= 44.0 &&
        value(node["offsetWidth"]) >= 44.0 &&
        fits(),
      )
    "bottomVisible" =>
      @js.any(value(rect(node)["bottom"]) <= value(win["innerHeight"]))
    "hasLabel" =>
      @js.any(
        !node["labels"]._get_by_index(0)["textContent"]
        .to_string()
        .trim()
        .is_empty(),
      )
    "expandLabels" => {
      expand(@js.array_from(node), 2)
      @js.null()
    }
    "tall" => @js.any(value(node["offsetHeight"]) >= 44.0)
    "sameRow" =>
      @js.any(
        @js.equal(
          win["firstRow"],
          node._call("querySelector", [@js.any("tbody tr")]),
        ),
      )
    "scrollableTable" =>
      @js.any(
        value(node["scrollWidth"]) > value(node["clientWidth"]) &&
        many(node, "td,th").all(cell => {
          style(cell)["whiteSpace"].to_string() == "nowrap"
        }),
      )
    "top" => rect(node)["top"]
    "fitsEditor" =>
      @js.any(
        fits() &&
        value(rect(node)["bottom"]) <= value(win["innerHeight"]) &&
        value(node["scrollWidth"]) <= value(node["clientWidth"]),
      )
    "focusedBelowStatus" =>
      @js.any(
        focused(node) &&
        value(rect(node)["top"]) >= value(rect(one("#status"))["bottom"]),
      )
    "visibleProgress" =>
      @js.any(
        value(node["value"]) == 0.35 &&
        value(rect(node)["top"]) >= 0.0 &&
        value(rect(node)["bottom"]) <= value(win["innerHeight"]),
      )
    "touchTarget" => @js.any(fits() && value(node["offsetHeight"]) >= 44.0)
    "controls" => list(@js.array_from(node).map(bounds))
    "verticalScroll" =>
      @js.any(
        fits() && value(node["scrollHeight"]) > value(node["clientHeight"]),
      )
    "fits" => @js.any(fits())
    "fileName" => node["files"]._get_by_index(0)["name"]
    _ => {
      @js.throw_error("unknown element probe " + op)
      @js.null()
    }
  }
}

///|
fn localized_fields() -> @js.Any {
  let fields = @js.new_object()
  for i, node in many(doc, "*") {
    let key = (if node["id"].to_string() == "" {
        node["tagName"]
      } else {
        node["id"]
      }).to_string() +
      "." +
      i.to_string()
    for
      name in [
        "title", "aria-label", "aria-valuetext", "placeholder", "content",
      ] {
      let attr = node._call("getAttribute", [@js.any(name)])
      if !@js.is_nullish(attr) {
        fields[key + name] = attr
      }
    }
    for j, child in @js.array_from(node["childNodes"]) {
      if value(child["nodeType"]) == 3.0 {
        fields[key + "." + j.to_string()] = child["data"]
      }
    }
  }
  fields
}

///|
fn phone() -> Bool {
  let plot = rect(one("#traffic-plot"))
  fits() &&
  @js.equal(rect(one("#wan-ip"))["top"], rect(one("#lan-ip"))["top"]) &&
  (
    value(win["innerWidth"]) > 800.0 ||
    (
      value(plot["left"]) <= 16.0 &&
      @js.equal(rect(one("#leases"))["left"], plot["left"])
    )
  ) &&
  ["theme", "language", "wifi-toggle", "traffic-pause"].all(id => {
    let box = rect(one("#" + id))
    value(box["width"]) >= 44.0 && value(box["height"]) >= 44.0
  })
}

///|
fn expanded() -> Bool {
  for
    label in many(
      doc, "#controller,#internet,#gateway-when,#wifi-when,#lease-when",
    ) {
    if @js.is_undefined(label["dataset"]["expanded"]) {
      expand([label], 2)
      label["dataset"]["expanded"] = @js.any("yes")
    }
  }
  let selection = win._call("getSelection", [])
  fn read_text(selector : String) -> String {
    ignore(selection._call("selectAllChildren", [one(selector)]))
    selection._call("toString", []).to_string()
  }
  let box = rect(one("#controller"))
  fits() &&
  value(box["left"]) >= 0.0 &&
  value(box["right"]) <= value(win["innerWidth"]) &&
  value(box["bottom"]) <= value(win["innerHeight"]) &&
  @js.equal(rect(one("#wan-ip"))["top"], rect(one("#lan-ip"))["top"]) &&
  read_text("#gateway-target") == "192.0.2.1" &&
  read_text("#wifi-name") == "منزل-Lab 5G" &&
  read_text("#lan-ip") == "10.42.0.1/24" &&
  read_text("#leases li :nth-child(2)") == "10.42.0.1"
}

///|
fn inspect_document(op : String, arg : @js.Any) -> @js.Any {
  match op {
    "fits" => @js.any(fits())
    "rtlReservations" | "rtlSetup" | "rtl" => {
      doc["documentElement"]["dir"] = @js.any("rtl")
      if op == "rtlReservations" {
        expand(
          many(doc, "#reservations button,#dhcp-status > span:first-child"),
          3,
        )
      }
      if op == "rtlSetup" {
        for node in many(doc, "#setup-edit,.setup-ready") {
          node["textContent"] = @js.any(
            "[" + node["textContent"].to_string().repeat(2) + "]",
          )
        }
      }
      @js.null()
    }
    "networkControls" =>
      list([bounds(one("#wifi-toggle")), bounds(one("#wired-toggle"))])
    "dnsLayout" => {
      doc["documentElement"]["dir"] = arg
      @js.any(
        fits() && value(one("#dns-wired summary")["offsetHeight"]) >= 44.0,
      )
    }
    "scrollY" => win["scrollY"]
    "expanded" => {
      doc["documentElement"]["dir"] = arg
      @js.any(expanded())
    }
    "scrolled" => @js.any(value(win["scrollY"]) > 40.0)
    "phone" => @js.any(phone())
    "fields" => localized_fields()
    "draft" => {
      let node = win["original"]
      list([
        win["performance"]["timeOrigin"],
        @js.any(focused(node)),
        node["value"],
        node["selectionStart"],
        node["selectionEnd"],
        @js.any(@js.equal(win["emitEvent"], win["previous"])),
        one("#traffic-plot")["dataset"]["points"],
        one("#total")["dataset"]["bytes"],
      ])
    }
    "splitMedia" => {
      win["splitMedia"] = @js.any(true)
      @js.null()
    }
    _ => {
      @js.throw_error("unknown action " + op)
      @js.null()
    }
  }
}
