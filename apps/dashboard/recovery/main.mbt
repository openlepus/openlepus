///|
fn main {
  let repair = @browser.by_id(@ui.FirmwareElement::Repair.id()).exists()
  let operation : @rescue.Operation = if repair { Repair } else { Install }
  @transfer.bind(@ascii.decode_lossy(operation.path()), recovery=true)
}
