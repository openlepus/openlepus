///|
/// A page is rendered from explicit capabilities, never from the build host's
/// environment. No runtime readings or device-specific settings enter the page.
pub(all) enum Profile {
  Host
  Guest
  Router
  Tf
  System
}

///|
pub fn Profile::filename(self : Profile, lang : @ui.Locale) -> String {
  let name = match self {
    Host => "host"
    Guest => "guest"
    Router => "router"
    Tf => "tf"
    System => "system"
  }
  "\{name}-\{lang.tag()}.html"
}
