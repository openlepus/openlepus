#!/bin/sh
# MOON_CC selects the C runtime ABI. Only link-core emits MoonBit machine code.
case "$1" in
  link-core) exec moonc "$@" -llvm-target aarch64-unknown-linux-musl -llvm-opt 2 ;;
  *) exec moonc "$@" ;;
esac
