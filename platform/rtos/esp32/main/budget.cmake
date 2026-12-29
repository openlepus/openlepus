# ESP-IDF 5.5.2 C2. Use SETUP as the proxy for the guest-only router.
# Defaults come from the pinned build. A fresh C2 map accounts for drift.
set(heap_start 0x3fcb67b0)
if(VARIANT STREQUAL "STA")
  set(heap_start 0x3fcb6760)
endif()
set(C2_MAP "" CACHE FILEPATH "Matching C2 plug.map for the C3 heap model")
if(C2_MAP)
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${C2_MAP}")
  file(STRINGS "${C2_MAP}" segment REGEX "^dram0_0_seg +0x3fca0000 +0x0002eb70 ")
  file(STRINGS "${C2_MAP}" heap_line REGEX "_heap_start = ABSOLUTE")
  if(NOT heap_line MATCHES "^[ ]*(0x[0-9a-fA-F]+)[ ]+_heap_start" OR
     NOT segment)
    message(FATAL_ERROR "Expected an ESP32-C2 application map")
  endif()
  string(REGEX MATCH "0x[0-9a-fA-F]+" heap_start "${heap_line}")
  if(heap_start LESS 0x3fca0000 OR heap_start GREATER_EQUAL 0x3fcceb70)
    message(FATAL_ERROR "C2 heap start outside the application DRAM segment")
  endif()
endif()
# C2 heap/port/esp32c2/memory_layout.c and bootloader.ld. The startup
# stack becomes another heap after scheduler start. Stress mode deliberately
# omits both the bootloader workspace and the reclaimed startup stack.
option(GUEST_STRESS "Restrict the guest to C2 linker slack" OFF)
if(GUEST_STRESS)
  math(EXPR early "0x3fca0000 + 0x2eb70 - ${heap_start}")
  set(late 0)
else()
  math(EXPR early "0x3fcdcb70 - ${heap_start}")
  math(EXPR late "0x3fcdf4bc - 0x3fcdcb70")
endif()
if(early LESS_EQUAL 0)
  message(FATAL_ERROR "No memory left for guest startup")
endif()
message(STATUS "C2 heap model: ${early} initial bytes, ${late} reclaimed bytes")
target_compile_definitions(${COMPONENT_LIB} PRIVATE
  GUEST_EARLY=${early} GUEST_LATE=${late})
