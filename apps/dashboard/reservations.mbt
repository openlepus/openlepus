///|
let reservations : @browser.EditorRef[@ui.Message] = controls.editor(
  @panels.editor,
  label=(key, i) => tr(ReservationField(label=tr(key), index=i + 1)),
)

///|
/// The editor owns its input values until a different reservation plan is
/// observed. Changing a pool count must never replace a focused input.
let editor_rows : @components.Rows[@model.AddressReservation] = @components.rows(
  @model.MAX_RESERVATIONS,
  trim=n => reservations.trim(n),
  read=i => {
    mac: reservations.input(i, ReservationMac).value(),
    address: reservations.input(i, ReservationIp).value(),
  },
  write=(i, row) => {
    reservations.input(i, ReservationMac).set_value(row.mac)
    reservations.input(i, ReservationIp).set_value(row.address)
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
  attr(@panels.reservation_section.id, "data-state", state)
  localized(@panels.reservation_section.hint.0, () => {
    if native {
      tr(ReservationHelp)
    } else {
      tr(SavedReservations)
    }
  })
  editor_rows.load(rows, create=i => reservations.append(i))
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
  reservations.access(
    full=editor_rows.full(),
    editable=access == Editable,
    removable=access != Locked,
  )
}

///|
fn remove_reservation(i : Int32) -> Unit {
  let access = readings.reservation_access()
  guard access != Locked && editor_rows.remove(i) else { return }
  if i < editor_rows.length() {
    reservations.input(i, ReservationMac).focus()
  } else if access == Editable {
    reservations.focus_add()
  } else if i > 0 {
    reservations.input(i - 1, ReservationMac).focus()
  } else {
    focus(@ui.wired_trial.apply)
  }
}

///|
fn bind_reservations() -> Unit {
  reservations.bind(on_remove=remove_reservation, on_add=() => {
    let access = readings.reservation_access()
    guard access == Editable &&
      editor_rows.add(i => reservations.append(i)) is Some(i) else {
      return
    }
    reservations.input(i, ReservationMac).focus()
  })
  controls.readings(
    @panels.dhcp,
    source=() => readings.sample.get().map(v => v.network.bind(current_dhcp)),
    present=() => {
      readings.sample.get().bind(v => v.network.map(n => n.dhcp is Some(_)))
    },
    fallback=None,
  )
  listeners.on_clear(
    @signals.watch_immediate(
      () => (readings.reservation_access(), editor_rows.length()),
      (state, _) => reservation_controls(state.0),
    ),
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
