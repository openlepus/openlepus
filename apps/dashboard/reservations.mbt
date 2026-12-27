///|
/// The editor owns its input values until a different reservation plan is
/// observed. Changing a pool count must never replace a focused input.
let editor_rows : @components.Rows[@model.AddressReservation] = @components.rows(
  @model.MAX_RESERVATIONS,
  trim=n => @browser.trim_rows(@ui.Element::ReservationList.id(), n),
  read=i => { mac: value(ReservationMac(i)), address: value(ReservationIp(i)), },
  write=(i, row) => {
    set_value(ReservationMac(i), row.mac)
    set_value(ReservationIp(i), row.address)
  },
)

///|
fn show_reservation_plan(
  rows : Array[@model.AddressReservation],
  native : Bool,
) -> Unit {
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
  reservation_controls(readings.reservation_access())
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
#derive(Eq)
priv enum ReservationAccess {
  Locked
  RemoveOnly
  Editable
}

///|
fn Readings::reservation_access(self : Readings) -> ReservationAccess {
  guard (self.actions)().wired.allows(Apply) &&
    self.sample.get() is Some({ network: Some(net), .. }) else {
    return Locked
  }
  match net.dhcp {
    Some({ storage: Ready, .. }) => Editable
    None if !net.settings.reservations.is_empty() => RemoveOnly
    _ => Locked
  }
}

///|
fn reservation_controls(access : ReservationAccess) -> Unit {
  let editable = access == Editable
  let removable = access != Locked
  disabled(AddReservation, !editable || editor_rows.full())
  for i in 0..<editor_rows.length() {
    for (_, id) in @panels.editor.inputs {
      @browser.set_read_only(id(i).id(), !editable)
    }
    disabled(RemoveReservation(i), !removable)
  }
}

///|
fn new_reservation(i : Int32) -> Unit {
  @browser.append_row(@panels.editor, i, identify=id => id.id())
  reservation_labels(i)
}

///|
fn reservation_labels(i : Int32) -> Unit {
  @panels.editor.labels(i, (id, key) => {
    attr(id, "aria-label", tr(ReservationField(label=tr(key), index=i + 1)))
  })
}

///|
fn remove_reservation(i : Int32) -> Unit {
  let access = readings.reservation_access()
  guard access != Locked && editor_rows.remove(i) else { return }
  reservation_controls(access)
  let target : @ui.Element = if i < editor_rows.length() {
    ReservationMac(i)
  } else if access == Editable {
    AddReservation
  } else if i > 0 {
    ReservationMac(i - 1)
  } else {
    @ui.wired_trial.apply
  }
  @browser.focus(target.id())
}

///|
fn bind_reservations() -> Unit {
  listeners.on_remove(@panels.editor.list.id(), remove_reservation)
  on_click(@panels.editor.add.1, () => {
    let access = readings.reservation_access()
    guard access == Editable && editor_rows.add(new_reservation) is Some(i) else {
      return
    }
    reservation_controls(access)
    @browser.focus(@ui.Element::ReservationMac(i).id())
  })
  listeners.on_clear(
    readings.network(n => n.dhcp is Some(_), present => {
      attr(DhcpStatus, "data-state", if present { "present" } else { "absent" })
    }),
  )
  listeners.on_clear(
    @components.observe(
      @panels.dhcp,
      () => readings.sample.get().map(v => v.network.bind(current_dhcp)),
      fallback=None,
      write_reading,
    ),
  )
  listeners.on_clear(
    @signals.watch_immediate(() => readings.reservation_access(), (access, _) => {
      reservation_controls(access)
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
