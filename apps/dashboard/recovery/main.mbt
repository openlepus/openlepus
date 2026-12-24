///|
fn main {
  let repair = @browser.has(@ui.FirmwareElement::Repair.id())
  let operation : @rescue.Operation = if repair { Repair } else { Install }
  @transfer.bind(@ascii.decode_lossy(operation.path()), recovery=true)
}
