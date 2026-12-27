///|
pub let dhcp : @components.ReadingsProps[
  @ui.Element,
  @model.DhcpStatus?,
  Reading,
] = {
  id: DhcpStatus,
  fields: [
    field(DhcpPool, status => {
      match status {
        Some({ pool: Some(pool), .. }) => Label(PoolUsage(pool))
        _ => Label(PoolUnknown)
      }
    }),
    field(LeaseStorage, status => {
      match status {
        None => Status("unknown", LeaseStorageUnknown)
        Some({ storage, .. }) =>
          Status(
            if storage == Ready {
              "ready"
            } else {
              "unavailable"
            },
            LeaseStorage(storage),
          )
      }
    }),
    field(PoolConflict, status => {
      if status is Some({ pool: Some({ declined, .. }), .. }) && declined > 0 {
        Label(AddressConflicts)
      } else {
        Blank
      }
    }),
    field(PoolEmpty, status => {
      if status is Some({ pool: Some({ available: 0, .. }), .. }) {
        Label(PoolEmpty)
      } else {
        Blank
      }
    }),
  ],
}

///|
pub fn dhcp_status() -> View {
  readings(dhcp, state="absent")
}

///|
fn dhcp_rules() -> @css.Stylesheet {
  [
    Group(
      [
        selector(LeaseStorage).not([@css.attr_eq("data-state", "ready")]),
        selector(PoolConflict),
        selector(PoolEmpty),
      ],
      [Color(Var(@design.c_warn))],
    ),
  ]
}
