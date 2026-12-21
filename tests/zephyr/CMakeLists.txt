cmake_minimum_required(VERSION 3.20)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(zephyr_probe)
zephyr_compile_options(-mno-outline-atomics)

set(sdk "$ENV{MOON_HOME}")
set(core "${sdk}/lib/core/_build/llvm/release/bundle")
set(switch_core "${CMAKE_CURRENT_SOURCE_DIR}/../../libs/model/switching/switch.mbt")
set(obj "${CMAKE_CURRENT_BINARY_DIR}/probe.o")
add_custom_command(OUTPUT ${obj}
  COMMAND moonc build-package ${CMAKE_CURRENT_SOURCE_DIR}/probe.mbt ${switch_core} -pkg probe
    -target llvm -i ${core}/builtin/builtin.mi:moonbitlang/core/builtin
    -i ${core}/prelude/prelude.mi:prelude -o probe.core
  COMMAND moonc link-core ${core}/builtin/builtin.core probe.core -main probe
    -exported_functions probe,egress,count -target llvm -llvm-target aarch64-none-elf
    -llvm-opt z -emit-llvm-ir -o probe.bc
  COMMAND llc -mattr=-neon,-fp-armv8 -filetype=obj probe.bc -o ${obj}
  COMMAND llvm-objcopy --redefine-sym main=probe_init ${obj}
  DEPENDS probe.mbt ${switch_core} ${core}/builtin/builtin.core VERBATIM)
set(runtime "${sdk}/lib/runtime/runtime.c")
set_source_files_properties(${runtime} PROPERTIES COMPILE_DEFINITIONS
  "MOONBIT_NATIVE_NO_SYS_HEADER;malloc=probe_alloc;free=probe_free")
target_include_directories(app PRIVATE ${sdk}/include)
target_sources(app PRIVATE main.c ${runtime} ${obj})
zephyr_ld_options(-Wl,--wrap=net_recv_data)
