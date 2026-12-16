#!/bin/sh
# MOON_CC selects the C runtime ABI. Only link-core emits MoonBit machine code.
# Moon moves long invocations into a response file, one argument per line.
# Inspect only the subcommand and leave the file intact for the compiler.
subcommand=$1
if [ "$subcommand" = -rsp-file ]; then
  IFS= read -r subcommand < "$2" || exit 1
fi
case "$subcommand" in
  link-core) exec moonc "$@" -llvm-target aarch64-unknown-linux-musl -llvm-opt 2 ;;
  *) exec moonc "$@" ;;
esac
