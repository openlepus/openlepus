name = "openlepus/http_probe"

version = "0.0.1"

license = "Apache-2.0"

preferred_target = "llvm"

supported_targets = "llvm"

options(
  "link-flags": [ "-llvm-target", "aarch64-pc-windows-msvc", "-llvm-opt", "z" ],
)

import {
  "justjavac/http_parser@0.1.0",
}
