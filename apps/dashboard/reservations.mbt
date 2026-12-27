///|
/// The editor owns its input values until a different reservation plan is
/// observed. Changing a pool count must never replace a focused input.
let editor_rows : @components.Rows[@model.AddressReservation] = @components.rows(
  @model.MAX_RESERVATIONS,
  trim=n => @browser.trim_rows(@panels.editor.list.id(), n),
  read=i => {
    mac: value(@panels.mac_input(i)),
    address: value(@panels.ip_input(i)),
  },
  write=(i, row) => {
    set_value(@panels.mac_input(i), row.mac)
    set_value(@panels.ip_input(i), row.address)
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
  editor_rows.load(rows, create=new_reservation)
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
  @browser.editor_access(
    @panels.editor,
    editor_rows,
    identify=id => id.id(),
    editable=access == Editable,
    removable=access != Locked,
  )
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
  let target : @ui.Element = if i < editor_rows.length() {
    @panels.mac_input(i)
  } else if access == Editable {
    @browser.focus_add(@panels.editor, identify=id => id.id())
    return
  } else if i > 0 {
    @panels.mac_input(i - 1)
  } else {
    @ui.wired_trial.apply
  }
  focus(target)
}

///|
fn bind_reservations() -> Unit {
  listeners.mount_editor(
    @panels.editor,
    identify=id => id.id(),
    on_remove=remove_reservation,
    on_add=() => {
      let access = readings.reservation_access()
      guard access == Editable && editor_rows.add(new_reservation) is Some(i) else {
        return
      }
      focus(@panels.mac_input(i))
    },
  )
  listeners.on_clear(
    readings.network(n => n.dhcp is Some(_), present => {
      attr(
        @panels.dhcp.id,
        "data-state",
        if present {
          "present"
        } else {
          "absent"
        },
      )
    }),
  )
  listeners.mount_readings(
    @panels.dhcp,
    identify=id => id.id(),
    labels~,
    () => readings.sample.get().map(v => v.network.bind(current_dhcp)),
    fallback=None,
    text=tr,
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
