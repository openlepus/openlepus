///|
pub(all) struct Assets {
  app : Bytes
  html : Bytes
  html_en : Bytes
  css : Bytes
  gateway : Bytes
  mark : Bytes
  icons : Bytes
}

///|
pub async fn load_assets(
  root~ : String,
  scripts~ : String,
  html~ : Bytes,
  html_en~ : Bytes,
  css~ : Bytes,
) -> Assets {
  {
    app: @fs.read_binary(scripts + @assets.SCRIPT_PATH),
    html,
    html_en,
    css,
    gateway: @fs.read_binary(root + "/gateway.webp"),
    mark: @fs.read_binary(root + @assets.MARK_PATH),
    icons: @fs.read_binary(root + "/icons.svg"),
  }
}

///|
pub async fn guest_assets(profile : @profiles.Profile) -> Assets {
  load_assets(
    root="/www",
    scripts="/www",
    html=@fs.read_binary("/www/" + profile.filename(ZhCN)),
    html_en=@fs.read_binary("/www/" + profile.filename(En)),
    css=@fs.read_binary("/www/style.css"),
  )
}

///|
pub(all) struct ResultBody {
  head : @protocol.Answer
  body : Bytes
}

///|
pub fn asset(mime : String, body : Bytes, lang~ : String = "") -> ResultBody {
  { head: @protocol.Answer::new(200, body.length(), mime~, lang~), body, }
}

///|
pub async fn page(
  assets : Assets,
  sample : async () -> @model.SystemStatus,
  path : String,
  lang : @ui.Locale,
) -> ResultBody {
  let script = @assets.JAVASCRIPT + "; charset=utf-8"
  match @routes.dashboard(Get, path) {
    Home =>
      asset(
        "text/html; charset=utf-8",
        if lang == En {
          assets.html_en
        } else {
          assets.html
        },
        lang=lang.tag(),
      )
    Script => asset(script, assets.app)
    Mark => asset(@assets.WEBP, assets.mark)
    _ =>
      match path {
        @model.SYSTEM_PATH => {
          let body = sample().encode() catch {
            err if @async.is_being_cancelled() => raise err
            _ => return message(lang, 503, Unavailable)
          }
          asset("application/json", @utf8.encode(body))
        }
        "/style.css" => asset("text/css; charset=utf-8", assets.css)
        "/gateway.webp" => asset(@assets.WEBP, assets.gateway)
        "/icons.svg" => asset("image/svg+xml", assets.icons)
        _ => message(lang, 404, NotFound)
      }
  }
}
