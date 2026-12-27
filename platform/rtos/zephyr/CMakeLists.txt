cmake_minimum_required(VERSION 3.20)
find_package(Zephyr REQUIRED HINTS $ENV{ZEPHYR_BASE})
project(zephyr_probe)
zephyr_compile_options(-mno-outline-atomics)

set(sdk "$ENV{MOON_HOME}")
set(core "${sdk}/lib/core/_build/llvm/release/bundle")
file(GLOB_RECURSE core_packages CONFIGURE_DEPENDS "${core}/*.core")
set(switch_core "${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/model/switching/switch.mbt")
list(APPEND switch_core "${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/model/switching/record.mbt"
  "${CMAKE_CURRENT_SOURCE_DIR}/../../../libs/model/service/trial.mbt")
set(root "${CMAKE_CURRENT_SOURCE_DIR}/../../..")
set(packet "${root}/_build/llvm/release/build/openlepus/model/packet")
file(GLOB packet_sources CONFIGURE_DEPENDS "${root}/libs/model/packet/*.mbt" "${root}/libs/model/packet/moon.pkg")
set(dhcp "${root}/_build/llvm/release/build/openlepus/model/service/dhcp")
set(dns "${root}/_build/llvm/release/build/openlepus/model/service/dns")
file(GLOB_RECURSE dns_sources CONFIGURE_DEPENDS "${root}/libs/model/service/dns/*.mbt"
  "${root}/libs/model/service/dns/*pkg")
file(GLOB_RECURSE dhcp_sources CONFIGURE_DEPENDS "${root}/libs/model/service/dhcp/*.mbt"
  "${root}/libs/model/service/dhcp/*pkg")
set(obj "${CMAKE_CURRENT_BINARY_DIR}/probe.o")
add_custom_command(OUTPUT ${obj}
  COMMAND ${CMAKE_COMMAND} -E chdir ${root} moon build libs/model/service/dhcp libs/model/service/dns --release --target llvm --deny-warn
  COMMAND moonc build-package ${CMAKE_CURRENT_SOURCE_DIR}/probe.mbt ${CMAKE_CURRENT_SOURCE_DIR}/loop.mbt ${CMAKE_CURRENT_SOURCE_DIR}/dns.mbt ${CMAKE_CURRENT_SOURCE_DIR}/network.mbt ${switch_core} -pkg probe
    -target llvm -i ${core}/builtin/builtin.mi:moonbitlang/core/builtin
    -i ${packet}/packet.mi:packet -i ${dns}/dns.mi:dns -i ${dhcp}/dhcp.mi:dhcp -i ${core}/prelude/prelude.mi:prelude -o probe.core
  COMMAND moonc link-core ${core_packages}
    ${packet}/packet.core ${dhcp}/internal/state/state.core ${dhcp}/internal/table/table.core
    ${dhcp}/rules/rules.core ${dhcp}/dhcp.core
    ${dns}/rules/rules.core ${dns}/dns.core probe.core -main probe
    -exported_functions switch_run -target llvm -llvm-target aarch64-none-elf
    -llvm-opt z -emit-llvm-ir -o probe.bc
  COMMAND llc -mattr=-neon,-fp-armv8 -filetype=obj probe.bc -o ${obj}
  COMMAND llvm-objcopy --redefine-sym main=probe_init ${obj}
  DEPENDS probe.mbt loop.mbt dns.mbt network.mbt ${packet_sources} ${dns_sources} ${dhcp_sources} ${switch_core} ${core_packages} VERBATIM)
set(runtime "${sdk}/lib/runtime/runtime.c")
set_source_files_properties(${runtime} PROPERTIES COMPILE_DEFINITIONS
  "MOONBIT_NATIVE_NO_SYS_HEADER;malloc=probe_alloc;free=probe_free")
target_include_directories(app PRIVATE ${sdk}/include)
target_sources(app PRIVATE main.c ${runtime} ${obj})
zephyr_ld_options(-Wl,--wrap=net_recv_data)

# Zephyr 4.3 sizes virtio buffers for the untagged header even with
# CONFIG_NET_VLAN. Use the configured maximum for this lab build only.
set(driver "${ZEPHYR_BASE}/drivers/ethernet/eth_virtio_net.c")
set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${driver}")
file(READ "${driver}" source)
string(REPLACE "NET_ETH_MTU + sizeof(struct net_eth_hdr)"
  "NET_ETH_MTU + NET_ETH_MAX_HDR_SIZE" adjusted "${source}")
get_target_property(sources drivers__ethernet SOURCES)
list(FILTER sources INCLUDE REGEX "eth_virtio_net[.]c$")
list(LENGTH sources matches)
if(source STREQUAL adjusted OR NOT matches EQUAL 1)
  message(FATAL_ERROR "Review virtio frame capacity for this Zephyr version")
endif()
set(copy "${CMAKE_CURRENT_BINARY_DIR}/eth_virtio_net.c")
file(CONFIGURE OUTPUT "${copy}" CONTENT "${adjusted}" @ONLY)
get_target_property(all_sources drivers__ethernet SOURCES)
list(REMOVE_ITEM all_sources ${sources})
set_property(TARGET drivers__ethernet PROPERTY SOURCES ${all_sources} "${copy}")
target_include_directories(drivers__ethernet PRIVATE "${ZEPHYR_BASE}/drivers/ethernet")

zephyr_linker_sources(SECTIONS sections.ld)
zephyr_linker_section(NAME http_resource_desc_management KVMA RAM_REGION GROUP RODATA_REGION)
target_sources(app PRIVATE management.c flash.c lan.c)
set(web_dir "${CMAKE_CURRENT_SOURCE_DIR}/../../../apps/dashboard/switch")
set(wasm "${CMAKE_CURRENT_BINARY_DIR}/switch.wasm")
add_custom_command(OUTPUT "${wasm}"
  COMMAND moon build apps/dashboard/switch --release --target wasm-gc --deny-warn
  COMMAND moon run tools/optimize.mbtx --target native --
    _build/wasm-gc/release/build/openlepus/dashboard/switch/switch.wasm "${wasm}"
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/../../.."
  DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/../../../tools/optimize.mbtx ${web_dir}/../moon.mod ${web_dir}/main.mbt ${web_dir}/browser.mbt ${web_dir}/moon.pkg VERBATIM)
generate_inc_file_for_target(app "${wasm}" "${ZEPHYR_BINARY_DIR}/include/generated/switch.inc")
set(switch_page "${CMAKE_CURRENT_BINARY_DIR}/switch.html")
add_custom_command(OUTPUT "${switch_page}"
  COMMAND moon run apps/manager/switch_page -- "${switch_page}" "${wasm}"
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/../../.."
  DEPENDS "${wasm}" ${web_dir}/../../manager/switch_page/main.mbt ${web_dir}/../../manager/internal/scripts/compile.mbt VERBATIM)
generate_inc_file_for_target(app "${switch_page}" "${ZEPHYR_BINARY_DIR}/include/generated/page.inc")
target_compile_options(subsys__net__lib__http PRIVATE -include "${CMAKE_CURRENT_SOURCE_DIR}/http_compat.h")
generate_inc_file_for_target(app "${CMAKE_CURRENT_SOURCE_DIR}/../../../assets/brand/symbol.svg" "${ZEPHYR_BINARY_DIR}/include/generated/symbol.inc")
