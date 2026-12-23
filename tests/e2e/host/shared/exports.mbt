///|
fn str(v : String) -> Json {
  Json::string(v)
}

///|
fn number(v : Int32) -> Json {
  Json::number(v.to_double())
}

///|
fn decimal(value : StringView, limit : Int32) -> Bool {
  !value.is_empty() &&
  value.length() <= limit &&
  value.iter().all(c => c is ('0'..<='9'))
}

///|
#export_name("build_path")
pub fn build_path(root : String, dir : String, file : String) -> String {
  let base = @path.Path(if dir == "" { "_build" } else { dir })
  let resolved = if base.is_absolute() {
    base
  } else {
    @path.Path(root).join(base)
  }
  resolved.join(@path.Path(file)).normalize().to_string()
}
