#!/usr/bin/env bash
# Never cache assembly with .incbin, including the personalized Rescue EFI.
set -euo pipefail
compile=false
source_c=false
for arg in "$@"; do
  case $arg in
    -c) compile=true ;;
    *.c) source_c=true ;;
    *.s|*.S|*.efi) exec clang "$@" ;;
  esac
done
if [[ $compile == true && $source_c == true ]]; then
  exec ccache clang "$@"
fi
exec clang "$@"
