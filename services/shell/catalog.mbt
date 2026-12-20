///|
/// The executable chooses one generated catalog before entering the login
/// command. This selection provides no authentication or service authority.
priv struct Catalog {
  names : () -> Array[String]
  dispatch : async (String, Array[String]) -> Int32?
}

///|
let catalog : Ref[Catalog?] = Ref(None)

///|
/// Install a catalog once in this process. A second selection is rejected.
pub fn configure_catalog(
  names : () -> Array[String],
  dispatch : async (String, Array[String]) -> Int32?,
) -> Bool {
  install_catalog(catalog, names, dispatch)
}

///|
fn install_catalog(
  slot : Ref[Catalog?],
  names : () -> Array[String],
  dispatch : async (String, Array[String]) -> Int32?,
) -> Bool {
  guard slot.val is None else { return false }
  slot.val = Some({ names, dispatch, })
  true
}
