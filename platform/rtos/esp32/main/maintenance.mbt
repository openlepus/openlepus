///|
const MANUAL_RECOVERY = true

///|
extern "C" fn verify_images() -> Int32 = "trial_verify"

///|
extern "C" fn recovery_token() -> Int32 = "recovery_token"

///|
extern "C" fn recovery_page(token : Int32) -> Int32 = "recovery_page"

///|
extern "C" fn manual_recovery() -> Int32 = "manual_recovery"

///|
fn prepare_trial() -> Int32 {
  if verify_images() == 1 {
    4
  } else {
    0
  }
}

///|
fn trial_page() -> Int32 {
  recovery_page(recovery_token())
}

///|
fn confirm_trial(state : Int32, value : String) -> Int32 {
  guard state == 4 && value == recovery_token().to_string() else { return 403 }
  manual_recovery()
}
