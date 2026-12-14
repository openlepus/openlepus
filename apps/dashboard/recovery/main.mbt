///|
fn bind_recovery(repair : String, approval : String, approve : String) -> Bool = "transfer" "bindRecovery"

///|
fn main {
  let repair = bind_recovery(
    @ui.FirmwareElement::Repair.id(),
    @ui.FirmwareElement::Approval.id(),
    @ui.FirmwareElement::Approve.id(),
  )
  let operation : @rescue.Operation = if repair { Repair } else { Install }
  @transfer.bind(@ascii.decode_lossy(operation.path()))
}
