///|
fn probe_submit(body : String, done : FuncRef[(String) -> Unit]) -> Unit {
  requests.keep(
    @transport.request(
      "POST",
      "/api/v1/diagnostics/probe",
      body,
      6000,
      131072,
      (status, body, _, _) => {
        done(if status >= 200 && status < 300 { body } else { "" })
      },
    ),
  )
}

///|
fn probe_enabled(enabled : Bool) -> Unit {
  for button in [@ui.Element::ProbeEcho, ProbeA, ProbeAAAA] {
    disabled(button, !enabled)
  }
}

///|
fn probe_result(response : @probe.Response) -> String {
  let target = match response.request {
    Echo(target) => target
    Resolve(name~, ..) => name
  }
  let result = match response.outcome {
    EchoReply(ms) => tr(ProbeReply(local_count(ms.to_string())))
    EchoNoReply => tr(ProbeNoReply)
    Unavailable => tr(ProbeUnavailable)
    DnsTimeout(server) => server + " · " + tr(ProbeTimeout)
    DnsAnswer(resolver~, rcode~, records~) => {
      let lines = records.map(record => {
        let kind = match record.kind {
          A => "A"
          AAAA => "AAAA"
          Cname => "CNAME"
        }
        record.owner + " " + kind + " " + record.value
      })
      resolver +
      " · " +
      (if rcode != 0 {
        tr(ProbeDnsCode(rcode.to_string()))
      } else if lines.is_empty() {
        tr(ProbeEmpty)
      } else {
        lines.join("\n")
      })
    }
  }
  target + "\n" + result
}

///|
let probe_reply : FuncRef[(String) -> Unit] = body => {
  probe_enabled(true)
  let response = Some(@probe.Response::decode(body)) catch { _ => None }
  match response {
    None => {
      set_label(ProbeStatus, ProbeUnavailable)
      text(ProbeOutput, "")
    }
    Some(response) => {
      set_label(ProbeStatus, ProbeSnapshot)
      localized(ProbeOutput, () => probe_result(response))
    }
  }
}

///|
fn start_probe(echo : Bool, ipv6 : Bool) -> Unit {
  let target = value(ProbeTarget).trim().to_owned()
  let resolver = value(ProbeResolver).trim().to_owned()
  let request : @probe.Request = if echo {
    Echo(target)
  } else {
    Resolve(
      name=target,
      resolver=if resolver.is_empty() { None } else { Some(resolver) },
      ipv6~,
    )
  }
  let body = request.encode() catch {
    _ => {
      set_label(ProbeStatus, ProbeInvalid)
      text(ProbeOutput, "")
      return
    }
  }
  probe_enabled(false)
  set_label(ProbeStatus, ProbeLoading)
  text(ProbeOutput, "")
  probe_submit(body, probe_reply)
}

///|
fn bind_network_probe() -> Unit {
  attr(ProbeTarget, "maxlength", "254")
  attr(ProbeResolver, "maxlength", "15")
  on_click(ProbeEcho, () => start_probe(true, false))
  on_click(ProbeA, () => start_probe(false, false))
  on_click(ProbeAAAA, () => start_probe(false, true))
}
