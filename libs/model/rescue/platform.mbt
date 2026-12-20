///|
/// These are the two firmware adapters linked into the Rescue images.
/// The boot path determines the network API and whether a disk can be read.
#derive(Eq, Debug)
pub(all) enum Platform {
  Uefi
  StandaloneUBoot
}

///|
#derive(Eq, Debug)
pub(all) enum NetworkPort {
  SimpleNetworkProtocol
  RawEthernet
}

///|
pub fn Platform::network(self : Platform) -> NetworkPort {
  match self {
    Uefi => SimpleNetworkProtocol
    StandaloneUBoot => RawEthernet
  }
}

///|
pub fn Platform::block_io(self : Platform) -> Bool {
  match self {
    Uefi => true
    StandaloneUBoot => false
  }
}

///|
/// Only a successful open needs the sector probe. An unavailable device
/// port says nothing about the presence or format of the attached media.
pub fn Platform::media(self : Platform, result : Int32) -> Media? {
  guard self.block_io() else { return Some(Unavailable) }
  match result {
    0 => Some(Missing)
    1 => None
    2 => Some(Multiple)
    3 => Some(Unsupported)
    _ => Some(Unreadable)
  }
}
