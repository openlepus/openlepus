///|
pub let dhcp : @components.ReadingsProps[
  @ui.Element,
  @model.DhcpStatus?,
  @components.Reading[@ui.Message],
] = {
  id: DhcpStatus,
  fields: [
    status => {
      match status {
        Some({ pool: Some(pool), .. }) => Label(PoolUsage(pool))
        _ => Label(PoolUnknown)
      }
    },
    status => {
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
    },
    status => {
      if status is Some({ pool: Some({ declined, .. }), .. }) && declined > 0 {
        Status("warning", AddressConflicts)
      } else {
        Blank
      }
    },
    status => {
      if status is Some({ pool: Some({ available: 0, .. }), .. }) {
        Status("warning", PoolEmpty)
      } else {
        Blank
      }
    },
  ],
}
