///|
let wordmark : String =
  #|  ___                       _
  #| / _ \  _ __    ___  _ __  | |      ___  _ __   _   _  ___
  #|| | | || '_ \  / _ \| '_ \ | |     / _ \| '_ \ | | | |/ __|
  #|| |_| || |_) ||  __/| | | || |___ |  __/| |_) || |_| |\__ \
  #| \___/ | .__/  \___||_| |_||_____| \___|| .__/  \__,_||___/
  #|       |_|                              |_|

///|
pub fn banner(environment : String) -> String {
  let indent = " ".repeat((59 - environment.length()).max(0) / 2)
  "\{wordmark}\n\n                     OpenLepus Router\n\{indent}\{environment}"
}
