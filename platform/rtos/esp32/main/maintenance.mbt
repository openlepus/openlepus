///|
const MANUAL_RECOVERY = true

///|
extern "C" fn verify_images() -> Int32 = "trial_verify"

///|
extern "C" fn recovery_token() -> Int32 = "recovery_token"

///|
extern "C" fn arm() -> Int32 = "trial_arm"

///|
extern "C" fn recovery_page(token : Int32) -> Int32 = "recovery_page"

///|
extern "C" fn manual_recovery() -> Int32 = "manual_recovery"

///|
fn prepare_trial() -> Int32 {
  // Keep the physical outlet off until Safeboot is selected and read back.
  let verified = verify_images() == 1
  @plug.trial_state(verified, false, verified && arm() == 1)
}

///|
fn trial_page() -> Int32 {
  recovery_page(recovery_token())
}

///|
fn confirm_trial(state : Int32, value : String) -> Int32 {
  guard state == 2 && value == recovery_token().to_string() else { return 403 }
  manual_recovery()
}
