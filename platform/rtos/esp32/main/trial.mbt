///|
const MANUAL_RECOVERY = false

///|
extern "C" fn verify_images() -> Int32 = "trial_verify"

///|
extern "C" fn receipt() -> Int32 = "trial_receipt"

///|
extern "C" fn arm() -> Int32 = "trial_arm"

///|
extern "C" fn elapsed() -> Int64 = "trial_elapsed"

///|
extern "C" fn nonce() -> Int32 = "trial_nonce"

///|
extern "C" fn select_app() -> Int32 = "trial_select"

///|
extern "C" fn save_receipt() -> Int32 = "trial_save"

///|
extern "C" fn recover() -> Unit = "trial_fail"

///|
extern "C" fn view_trial(token : Int32) -> Int32 = "trial_view"

///|
extern "C" fn acknowledge() -> Int32 = "trial_ack"

///|
fn prepare_trial() -> Int32 {
  let verified = verify_images() == 1
  let known = verified && receipt() == 1
  let state = @plug.trial_state(verified, known, false)
  if state == 1 {
    @plug.trial_state(verified, known, arm() == 1)
  } else {
    state
  }
}

///|
fn trial_page() -> Int32 { view_trial(nonce()) }

///|
fn confirm_trial(state : Int32, value : String) -> Int32 {
  let token = nonce()
  let accepted = @plug.trial_accept(state, token != 0 && value == token.to_string(), elapsed())
  guard accepted else { return 403 }
  let selected = select_app() == 1
  let saved = selected && save_receipt() == 1
  guard @plug.trial_confirmed(state, accepted, selected, saved) else {
    recover()
    return 500
  }
  acknowledge()
}
