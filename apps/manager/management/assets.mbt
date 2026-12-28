///|
pub(all) struct Assets {
  html : Bytes
  html_en : Bytes
  transfer : Bytes
  loader : Bytes
  css : Bytes
  gateway : Bytes
  mark : Bytes
  icons : Bytes
  wasm : Bytes
}

///|
pub async fn load_assets(
  root~ : String,
  scripts~ : String,
  wasm~ : String,
  html~ : Bytes,
  html_en~ : Bytes,
  css~ : Bytes,
) -> Assets {
  {
    html,
    html_en,
    transfer: @fs.read_binary(scripts + @assets.TRANSFER_PATH),
    loader: @fs.read_binary(scripts + "/bridge.js"),
    css,
    gateway: @fs.read_binary(root + "/gateway.webp"),
    mark: @fs.read_binary(root + @assets.MARK_PATH),
    icons: @fs.read_binary(root + "/icons.svg"),
    // Use the entry declared by this page, even in a reused build directory.
    wasm: if html.find(b"/web.wasm") is Some(_) {
      @fs.read_binary(wasm)
    } else {
      b""
    },
  }
}

///|
pub async fn guest_assets(profile : @profiles.Profile) -> Assets {
  load_assets(
    root="/www",
    scripts="/www",
    wasm="/www/web.wasm",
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
    Transfer => asset(script, assets.transfer)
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
        "/bridge.js" => asset(script, assets.loader)
        "/style.css" => asset("text/css; charset=utf-8", assets.css)
        "/gateway.webp" => asset(@assets.WEBP, assets.gateway)
        "/icons.svg" => asset("image/svg+xml", assets.icons)
        "/web.wasm" if !assets.wasm.is_empty() =>
          asset("application/wasm", assets.wasm)
        _ => message(lang, 404, NotFound)
      }
  }
}
