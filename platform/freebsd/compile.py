"""Use the pinned Moon CLI's package order with an ARM64 LLVM link step."""
import os
import sys
from pathlib import Path
import shlex
import subprocess

package = sys.argv[1]
plan = subprocess.check_output(
    ["moon", "build", package, "--target", "llvm", "--dry-run"], text=True
)
linked = False
for line in plan.splitlines():
    args = [
        part.replace("$MOON_TOOLCHAIN_ROOT", os.environ["MOON_TOOLCHAIN_ROOT"])
        .replace("$MOON_HOME", os.environ["MOON_HOME"])
        for part in shlex.split(line)
    ]
    if args[:2] == ["moonc", "build-package"]:
        flags = args.index("-all-pkgs")
        args[flags + 1] = "_build/llvm/debug/check/all_pkgs.json"
        Path(args[args.index("-o") + 1]).parent.mkdir(parents=True, exist_ok=True)
    elif args[:2] == ["moonc", "link-core"]:
        args[args.index("-o") + 1] = f"../{Path(package).name}.o"
        args.extend(["-llvm-target", "aarch64-unknown-freebsd14.4", "-llvm-opt", "2"])
        linked = True
    else:
        continue
    subprocess.run(args, check=True)
if not linked:
    raise RuntimeError("missing LLVM link step")
