///|
/// Only authenticated device reads reach this handler. Return a stable
/// observation code, never a device path, raw sector or installation action.
async fn media_sample(
  lang : @ui.Locale,
  read : async () -> @rescue.Media,
) -> ResultBody {
  let media = read() catch {
    err if @async.is_being_cancelled() => raise err
    @media_probe.Denied => return message(lang, 403, DiskDenied)
    _ => return message(lang, 503, DiskUnavailable)
  }
  asset("text/plain; charset=utf-8", @utf8.encode(media.code()))
}
