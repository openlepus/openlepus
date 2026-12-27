///|
#derive(Eq)
pub(all) enum Reading {
  Address(String)
  Counters(String, String)
  Label(@ui.Message)
  Storage(@model.LeaseStorage?)
  Blank
}

///|
pub fn port(
  name : @ui.Port,
) -> Array[@components.Field[@ui.Element, @model.PortStatus, Reading]] {
  [
    @components.field(Ip(name), p => Address(p.address)),
    @components.field(Flow(name), p => Counters(p.rx, p.tx)),
  ]
}

///|
pub let dhcp : Array[
  @components.Field[@ui.Element, @model.DhcpStatus?, Reading],
] = [
  @components.field(DhcpPool, status => {
    match status {
      Some({ pool: Some(pool), .. }) => Label(PoolUsage(pool))
      _ => Label(PoolUnknown)
    }
  }),
  @components.field(LeaseStorage, status => Storage(status.map(s => s.storage))),
  @components.field(PoolConflict, status => {
    if status is Some({ pool: Some({ declined, .. }), .. }) && declined > 0 {
      Label(AddressConflicts)
    } else {
      Blank
    }
  }),
  @components.field(PoolEmpty, status => {
    if status is Some({ pool: Some({ available: 0, .. }), .. }) {
      Label(PoolEmpty)
    } else {
      Blank
    }
  }),
]

///|
pub let editor : @components.Editor[@ui.Element, @ui.Message] = @components.editor(
  ReservationList,
  ReservationRow,
  [
    (ReservationMac, i => ReservationMac(i)),
    (ReservationIp, i => ReservationIp(i)),
  ],
  remove=(RemoveReservation, i => RemoveReservation(i)),
  add=(AddReservation, AddReservation),
)
