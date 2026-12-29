cmake_minimum_required(VERSION 3.16)
include($ENV{IDF_PATH}/tools/cmake/project.cmake)
idf_build_set_property(MINIMAL_BUILD ON)
set(VARIANT STA CACHE STRING "STA, SETUP, APSTA or ROUTER")
option(POWER_TRIAL "Enable the guarded power output" OFF)
option(INTERNET_TRIAL "Allow public IPv4 forwarding in a guarded APSTA build" OFF)
project(plug)
if(INTERNET_TRIAL AND NOT VARIANT STREQUAL "APSTA")
  message(FATAL_ERROR "Internet trial requires APSTA")
endif()
if(VARIANT MATCHES "^(APSTA|ROUTER)$")
  idf_component_get_property(lwip_lib lwip COMPONENT_LIB)
  # Exercise the same TCP cleanup policy on the two-link guest. Keep
  # established TCP, UDP and the endpoint TCP stack's MSL unchanged.
  if(INTERNET_TRIAL OR VARIANT STREQUAL "ROUTER")
    target_compile_definitions(${lwip_lib} PRIVATE
      IP_NAPT_TIMEOUT_MS_TCP_DISCON=5000 NAPT_TMR_INTERVAL=1000)
  endif()
  if(INTERNET_TRIAL)
    target_compile_definitions(${lwip_lib} PRIVATE IP_NAPT_MAX=64)
  else()
    target_compile_definitions(${lwip_lib} PRIVATE IP_NAPT_MAX=16)
  endif()
  if(VARIANT STREQUAL "APSTA")
    target_compile_definitions(${lwip_lib} PRIVATE
      ESP_IDF_LWIP_HOOK_FILENAME="${CMAKE_CURRENT_SOURCE_DIR}/main/forward.h")
  endif()
endif()

if(CONFIG_PARTITION_TABLE_CUSTOM)
  if(NOT CONFIG_PARTITION_TABLE_FILENAME STREQUAL "safeboot.csv" OR
     NOT VARIANT MATCHES "^(STA|SETUP|APSTA)$" OR CONFIG_SECURE_FLASH_ENC_ENABLED OR
     (VARIANT STREQUAL "SETUP" AND NOT POWER_TRIAL) OR
     NOT CONFIG_PARTITION_TABLE_OFFSET EQUAL 0x8000 OR
     NOT CONFIG_ESPTOOLPY_FLASHSIZE_4MB OR
     CONFIG_BOOTLOADER_APP_ROLLBACK_ENABLE OR CONFIG_BOOTLOADER_APP_ANTI_ROLLBACK)
    message(FATAL_ERROR "Trial requires the unencrypted single-slot STA or guarded AP layout")
  endif()
  # IDF otherwise places plug.bin over the factory recovery image.
  foreach(t flash app-flash)
    foreach(prop IMAGES FLASH_FILE FLASH_ENTRY)
      set_property(TARGET ${t} PROPERTY ${prop} "")
    endforeach()
    esptool_py_flash_target_image(${t} app 0xe0000 "${CMAKE_BINARY_DIR}/plug.bin")
  endforeach()
  add_custom_target(virtual-media-only COMMAND ${CMAKE_COMMAND} -E false)
  foreach(t flash app-flash erase-flash bootloader-flash partition-table-flash
            otadata-flash erase-otadata encrypted-flash encrypted-app-flash)
    if(TARGET ${t})
      add_dependencies(${t} virtual-media-only)
    endif()
  endforeach()
  if(IDF_TARGET STREQUAL "esp32c2")
    add_custom_target(app0-only
      COMMAND ${CMAKE_COMMAND} -E rm -f export/app0.bin
      COMMAND ${CMAKE_COMMAND} "-DPYTHON=${PYTHON}" -P "${CMAKE_CURRENT_SOURCE_DIR}/check-trial.cmake"
      COMMAND ${CMAKE_COMMAND} -E make_directory export
      COMMAND ${CMAKE_COMMAND} -E copy plug.bin export/app0.bin
      DEPENDS app partition-table VERBATIM)
  endif()
endif()
