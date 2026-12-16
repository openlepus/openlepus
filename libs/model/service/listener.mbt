///|
#derive(Eq, Debug)
pub(all) enum Subnet {
  Lan
  Radio
}

///|
#derive(Eq, Debug)
pub(all) enum Role {
  Dhcp
  Dns
}

///|
#derive(Eq, Debug)
pub(all) enum Layout {
  Combined
  Split
}

///|
/// The epoch belongs to the running controller, independent of the PID or
/// provider. A new controller never inherits work from an earlier runtime.
#derive(Eq, Debug)
pub(all) struct Instance {
  subnet : Subnet
  role : Role
  epoch : UInt64
}

///|
#derive(Eq, Debug)
pub(all) enum Resolver {
  LocalOnly
  Static(String)
  FromLease
}

///|
/// Derived from the controller's validated settings. The interface, storage
/// and transport bindings belong to the adapter, never to a public snapshot.
#derive(Eq, Debug)
pub(all) struct Intent {
  subnet : Subnet
  address : String
  mask : String
  first : String
  last : String
  resolver : Resolver
}

///|
/// Capture before crossing an asynchronous boundary. Even when both roles
/// share one worker, a DNS response cannot publish a DHCP observation.
pub fn[T] capture(runtime : Runtime[(Subnet, Role), T]) -> Instance {
  let (subnet, role) = runtime.config()
  { subnet, role, epoch: runtime.snapshot().epoch, }
}

///|
pub fn[T] observe(
  runtime : Runtime[(Subnet, Role), T],
  instance : Instance,
  value : T?,
) -> Bool {
  runtime.config() == (instance.subnet, instance.role) &&
  runtime.publish(instance.epoch, value)
}
