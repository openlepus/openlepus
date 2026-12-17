# Source from the repository root before entering the pinned U-Boot tree.
uboot_cache_driver=$PWD/tools/uboot-cc.sh

uboot_make() {
  local compiler=clang options=()
  if [[ -n ${OPENLEPUS_UBOOT_CCACHE:-} ]]; then
    # Only target C objects are reusable across fresh build directories.
    local -x CCACHE_DIR=$OPENLEPUS_UBOOT_CCACHE CCACHE_BASEDIR=$PWD
    local -x CCACHE_COMPILERCHECK=content
    compiler=$uboot_cache_driver
    options+=("KCFLAGS=-fdebug-prefix-map=$PWD=.")
  fi

  # U-Boot's default Clang flags select an external GNU assembler. Keep
  # the integrated assembler and avoid out-of-line atomic runtime calls.
  make -s HOSTCC=clang HOSTCXX=clang++ HOSTLDFLAGS=-fuse-ld=lld \
    CROSS_COMPILE= CLANG_FLAGS= "CC=$compiler --target=aarch64-linux-gnu -mno-outline-atomics" \
    LD=ld.lld AR=llvm-ar NM=llvm-nm STRIP=llvm-strip \
    OBJCOPY=llvm-objcopy OBJDUMP=llvm-objdump READELF=llvm-readelf \
    "${options[@]}" "$@"
}
