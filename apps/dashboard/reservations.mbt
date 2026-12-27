///|
/// The editor owns its input values until a different reservation plan is
/// observed. Changing a pool count must never replace a focused input.
let editor_rows : @components.Rows[@model.AddressReservation] = @components.rows(
  @model.MAX_RESERVATIONS,
  trim=n => trim_rows(@ui.Element::ReservationList.id(), n),
  read=i => { mac: value(ReservationMac(i)), address: value(ReservationIp(i)), },
  write=(i, row) => {
    set_value(ReservationMac(i), row.mac)
    set_value(ReservationIp(i), row.address)
  },
)

///|
let reservation_provider : Ref[Bool] = Ref(false)

///|
fn show_reservation_plan(
  rows : Array[@model.AddressReservation],
  native : Bool,
) -> Unit {
  reservation_provider.val = native
  let state = if native {
    "present"
  } else if rows.is_empty() {
    "absent"
  } else {
    "saved"
  }
  attr(Reservations, "data-state", state)
  localized(ReservationHint, () => {
    if native {
      tr(ReservationHelp)
    } else {
      tr(SavedReservations)
    }
  })
  editor_rows.load(rows, create=new_reservation)
  reservation_controls()
}

///|
fn reservation_draft(
  normalize~ : Bool = false,
) -> Array[@model.AddressReservation] {
  let rows = editor_rows.draft()
  guard normalize else { return rows }
  rows.map(r => { ..r, mac: @model.mac_address(r.mac).unwrap_or(r.mac), })
}

///|
fn can_edit_reservations(remove~ : Bool = false) -> Bool {
  guard (readings.actions)().wired.allows(Apply) &&
    readings.sample.get() is Some({ network: Some(net), .. }) else {
    return false
  }
  match net.dhcp {
    Some(status) => status.storage == Ready
    None => remove && !net.settings.reservations.is_empty()
  }
}

///|
fn reservation_controls() -> Unit {
  let editable = can_edit_reservations()
  let removable = can_edit_reservations(remove=true)
  disabled(AddReservation, !editable || editor_rows.full())
  for i in 0..<editor_rows.length() {
    for (_, id) in @panels.inputs {
      read_only(id(i).id(), !editable)
    }
    disabled(RemoveReservation(i), !removable)
  }
}

///|
fn new_reservation(i : Int32) -> Unit {
  append_reservation(
    @ui.Element::ReservationList.id(),
    @ui.Element::ReservationRow.id(),
    @ui.Element::ReservationMac(i).id(),
    @ui.Element::ReservationIp(i).id(),
    @ui.Element::RemoveReservation(i).id(),
    index => remove_reservation(index),
  )
  reservation_labels(i)
}

///|
fn reservation_labels(i : Int32) -> Unit {
  let label = fn(id : @ui.Element, key : @ui.Message) {
    attr(id, "aria-label", tr(ReservationField(label=tr(key), index=i + 1)))
  }
  for (key, id) in @panels.inputs {
    label(id(i), key)
  }
  label(RemoveReservation(i), RemoveReservation)
}

///|
fn remove_reservation(i : Int32) -> Unit {
  guard can_edit_reservations(remove=true) && editor_rows.remove(i) else {
    return
  }
  reservation_controls()
  let target : @ui.Element = if i < editor_rows.length() {
    ReservationMac(i)
  } else if reservation_provider.val {
    AddReservation
  } else if i > 0 {
    ReservationMac(i - 1)
  } else {
    @ui.wired_trial.apply
  }
  focus(target.id())
}

///|
fn bind_reservations() -> Unit {
  on_click(AddReservation, () => {
    guard can_edit_reservations() && editor_rows.add(new_reservation) is Some(i) else {
      return
    }
    reservation_controls()
    focus(@ui.Element::ReservationMac(i).id())
  })
  let paint = @components.bindings(@panels.dhcp, write_reading)
  ignore(
    readings.network(n => n.dhcp is Some(_), present => {
      attr(DhcpStatus, "data-state", if present { "present" } else { "absent" })
    }),
  )
  ignore(
    readings.observe(
      v => v.network.bind(current_dhcp),
      d => paint(Some(Some(d))),
      on_gap=() => paint(Some(None)),
    ),
  )
  ignore(
    readings.network(net => net.dhcp.map(status => status.storage), _ => {
      reservation_controls()
    }),
  )
  ignore(
    readings.controls(actions => actions.wired.allows(Apply), _ => {
      reservation_controls()
    }),
  )
}

///|
fn current_dhcp(n : @model.NetworkSample) -> @model.DhcpStatus? {
  if n.controller == Some(Current) {
    n.dhcp
  } else {
    None
  }
}
