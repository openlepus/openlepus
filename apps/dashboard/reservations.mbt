///|
/// The editor owns its input values until a different reservation plan is
/// observed. Changing a pool count must never replace a focused input.
let reservation_count : Ref[Int32] = Ref(0)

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
  display_reservations(rows)
}

///|
fn reservation_draft(
  normalize~ : Bool = false,
) -> Array[@model.AddressReservation] {
  Array::makei(reservation_count.val, i => {
    let mac = value(ReservationMac(i))
    {
      mac: if normalize {
        @model.mac_address(mac).unwrap_or(mac)
      } else {
        mac
      },
      address: value(ReservationIp(i)),
    }
  })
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
  disabled(
    AddReservation,
    !editable || reservation_count.val >= @model.MAX_RESERVATIONS,
  )
  for i in 0..<reservation_count.val {
    read_only(@ui.Element::ReservationMac(i).id(), !editable)
    read_only(@ui.Element::ReservationIp(i).id(), !editable)
    disabled(RemoveReservation(i), !removable)
  }
}

///|
fn new_reservation() -> Unit {
  let i = reservation_count.val
  let mac = @ui.Element::ReservationMac(i)
  let address = @ui.Element::ReservationIp(i)
  let remove = @ui.Element::RemoveReservation(i)
  append_reservation(
    @ui.Element::ReservationList.id(),
    @ui.Element::ReservationRow.id(),
    mac.id(),
    address.id(),
    remove.id(),
    index => remove_reservation(index),
  )
  reservation_labels(i)
  reservation_count.val += 1
}

///|
fn reservation_labels(i : Int32) -> Unit {
  for
    (id, label) in [
      (@ui.Element::ReservationMac(i), @ui.Message::ReservationMac),
      (ReservationIp(i), ReservationIp),
      (RemoveReservation(i), RemoveReservation),
    ] {
    attr(id, "aria-label", tr(ReservationField(label=tr(label), index=i + 1)))
  }
}

///|
fn display_reservations(rows : Array[@model.AddressReservation]) -> Unit {
  let count = rows.length().min(@model.MAX_RESERVATIONS)
  let list = @ui.Element::ReservationList.id()
  trim_rows(list, count)
  reservation_count.val = reservation_count.val.min(count)
  while reservation_count.val < count {
    new_reservation()
  }
  for i in 0..<count {
    set_value(ReservationMac(i), rows[i].mac)
    set_value(ReservationIp(i), rows[i].address)
  }
  reservation_controls()
}

///|
fn remove_reservation(index : Int32) -> Unit {
  guard can_edit_reservations(remove=true) &&
    index >= 0 &&
    index < reservation_count.val else {
    return
  }
  let rows = reservation_draft()
  ignore(rows.remove(index))
  display_reservations(rows)
  if index < rows.length() {
    focus(@ui.Element::ReservationMac(index).id())
  } else if reservation_provider.val {
    focus(@ui.Element::AddReservation.id())
  } else if !rows.is_empty() {
    focus(@ui.Element::ReservationMac(index - 1).id())
  } else {
    focus(@ui.wired_trial.apply.id())
  }
}

///|
fn unknown_dhcp() -> Unit {
  attr(LeaseStorage, "data-state", "unknown")
  set_label(LeaseStorage, LeaseStorageUnknown)
  set_label(DhcpPool, PoolUnknown)
  text(PoolEmpty, "")
  text(PoolConflict, "")
}

///|
fn display_dhcp(status : @model.DhcpStatus?, controlled : Bool) -> Unit {
  let state = if status is Some(_) { "present" } else { "absent" }
  attr(DhcpStatus, "data-state", state)
  guard status is Some({ storage, pool, }) else { return }
  guard controlled else { return unknown_dhcp() }
  attr(
    LeaseStorage,
    "data-state",
    if storage == Ready {
      "ready"
    } else {
      "unavailable"
    },
  )
  set_label(LeaseStorage, LeaseStorage(storage))
  localized(DhcpPool, () => {
    match pool {
      Some(usage) => tr(PoolUsage(usage))
      None => tr(PoolUnknown)
    }
  })
  localized(PoolEmpty, () => {
    if pool is Some({ available: 0, .. }) {
      tr(PoolEmpty)
    } else {
      ""
    }
  })
  localized(PoolConflict, () => {
    if pool is Some({ declined, .. }) && declined > 0 {
      tr(AddressConflicts)
    } else {
      ""
    }
  })
}

///|
fn bind_reservations() -> Unit {
  on_click(AddReservation, () => {
    guard can_edit_reservations() &&
      reservation_count.val < @model.MAX_RESERVATIONS else {
      return
    }
    new_reservation()
    reservation_controls()
    focus(@ui.Element::ReservationMac(reservation_count.val - 1).id())
  })
  ignore(
    readings.network(net => (net.dhcp, net.controller == Some(Current)), data => {
      display_dhcp(data.0, data.1)
    }),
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
