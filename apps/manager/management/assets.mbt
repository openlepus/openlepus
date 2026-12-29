///|
pub(all) struct Assets {
  paths : Map[String, String]
  compressed : Map[String, Bytes]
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
  profile~ : @profiles.Profile,
  html~ : Bytes,
  html_en~ : Bytes,
  css~ : Bytes,
) -> Assets {
  let compressed : Map[String, Bytes] = Map([])
  for
    name in [
      "app.js",
      "style.css",
      "icons.svg",
      profile.filename(En),
      profile.filename(ZhCN),
    ] {
    let path = scripts + "/" + name + ".gz"
    if @fs.exists(path) {
      let key = if name.has_suffix(".html") {
        if name == profile.filename(En) {
          "en"
        } else {
          "zh-CN"
        }
      } else {
        "/" + name
      }
      compressed[key] = @fs.read_binary(path)
    }
  }
  let app = @fs.read_binary(scripts + @assets.SCRIPT_PATH)
  let gateway = @fs.read_binary(root + "/gateway.webp")
  let mark = @fs.read_binary(root + @assets.MARK_PATH)
  let icons = @fs.read_binary(root + "/icons.svg")
  let paths : Map[String, String] = Map([])
  for
    (path, body) in [
      (@assets.SCRIPT_PATH, app),
      ("/style.css", css),
      ("/gateway.webp", gateway),
      (@assets.MARK_PATH, mark),
      ("/icons.svg", icons),
    ] {
    paths[@artifacts.versioned(path, body)] = path
  }
  { paths, compressed, app, html, html_en, css, gateway, mark, icons, }
}

///|
pub async fn guest_assets(profile : @profiles.Profile) -> Assets {
  load_assets(
    root="/www",
    profile~,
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
  gzip~ : Bool = false,
) -> ResultBody {
  // Resolve only exact current fingerprints. Stable aliases serve older clients.
  let path = assets.paths.get(path).unwrap_or(path)
  fn resource(mime : String, raw : Bytes, lang : String) -> ResultBody {
    let key = if lang.is_empty() { path } else { lang }
    if gzip && assets.compressed.get(key) is Some(body) {
      {
        head: @protocol.Answer::new(200, body.length(), mime~, lang~, gzip=true),
        body,
      }
    } else {
      asset(mime, raw, lang~)
    }
  }
  let script = @assets.JAVASCRIPT + "; charset=utf-8"
  match @routes.dashboard(Get, path) {
    Home =>
      resource(
        "text/html; charset=utf-8",
        if lang == En {
          assets.html_en
        } else {
          assets.html
        },
        lang.tag(),
      )
    Script => resource(script, assets.app, "")
    Mark => asset(@assets.WEBP, assets.mark)
    _ =>
      match path {
        "/api/v1/hardware" => {
          let model = probe("/sys/firmware/devicetree/base/model")
          let hardware = if model == "—" {
            probe("/sys/class/dmi/id/product_name")
          } else {
            model
          }
          let kernel = probe("/proc/sys/kernel/ostype") +
            " " +
            probe("/proc/sys/kernel/osrelease")
          asset(
            "text/plain; charset=utf-8",
            @utf8.encode(hardware + "\n" + kernel),
          )
        }
        @model.SYSTEM_PATH => {
          let body = sample().encode() catch {
            err if @async.is_being_cancelled() => raise err
            _ => return message(lang, 503, Unavailable)
          }
          asset("application/json", @utf8.encode(body))
        }
        "/style.css" => resource("text/css; charset=utf-8", assets.css, "")
        "/gateway.webp" => asset(@assets.WEBP, assets.gateway)
        "/icons.svg" => resource("image/svg+xml", assets.icons, "")
        _ => message(lang, 404, NotFound)
      }
  }
}

///|
/// Only read public, static model and OS names. Never export serial numbers.
async fn probe(path : String) -> String {
  let value = @fs.read_text(path) catch {
    err if @async.is_being_cancelled() => raise err
    _ => return "—"
  }
  let clean = value.replace_all(old="\u0000", new="").trim()
  if clean.is_empty() || clean.length() > 128 || clean.contains("\n") {
    "—"
  } else {
    clean.to_owned()
  }
}
