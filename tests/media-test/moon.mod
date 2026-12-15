name = "openlepus/media_test"

version = "0.0.1"

license = "Apache-2.0"

preferred_target = "llvm"

supported_targets = "llvm"

options(
  "link-flags": [ "-llvm-target", "aarch64-pc-windows-msvc", "-llvm-opt", "z" ],
)

import {
  "openlepus/installer@0.0.1",
}
