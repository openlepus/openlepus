# Match the 3072-byte table, including its checksum and erased tail.
file(SHA256 partition_table/partition-table.bin table)
if(NOT table STREQUAL "df5164adef86e2e25528e7ff467f688838d319dd4515ba1a2ba41a9d35a4b73f")
  message(FATAL_ERROR "Unknown recovery layout")
endif()
file(SIZE plug.bin size)
if(size GREATER 0x2d0000)
  message(FATAL_ERROR "Image exceeds app0")
endif()
file(READ flasher_args.json manifest)
string(JSON count LENGTH "${manifest}" flash_files)
string(JSON app GET "${manifest}" flash_files 0xe0000)
if(NOT count EQUAL 1 OR NOT app STREQUAL "plug.bin")
  message(FATAL_ERROR "Expected app0 only")
endif()
string(JSON chip GET "${manifest}" extra_esptool_args chip)
string(JSON encrypted GET "${manifest}" app encrypted)
string(JSON offset GET "${manifest}" app offset)
string(JSON filename GET "${manifest}" app file)
if(NOT chip STREQUAL "esp32c2" OR NOT encrypted STREQUAL "false" OR
   NOT offset STREQUAL "0xe0000" OR NOT filename STREQUAL "plug.bin")
  message(FATAL_ERROR "Expected an unencrypted ESP32-C2 app0 manifest")
endif()

# esptool 4 reports invalid checksums in its output even on a successful exit.
# Match the linked ELF as well, since a bootloader can have a valid image header.
execute_process(
  COMMAND "${PYTHON}" -m esptool --chip esp32c2 image_info --version 2 plug.bin
  RESULT_VARIABLE result OUTPUT_VARIABLE report)
file(SHA256 plug.elf elf)
if(NOT result STREQUAL "0" OR
   NOT report MATCHES "Chip ID: 12 [(]ESP32-C2[)]" OR
   NOT report MATCHES "Flash size: 4MB" OR
   NOT report MATCHES "Project name: plug[\r\n]" OR
   NOT report MATCHES "ELF file SHA256: ${elf}" OR
   NOT report MATCHES "Checksum: 0x[0-9a-f]+ [(]valid[)]" OR
   NOT report MATCHES "Validation hash: ([0-9a-f]+) [(]valid[)]")
  message(FATAL_ERROR "Expected a verified 4 MiB ESP32-C2 plug application")
endif()

# image_info accepts a valid image followed by unrelated flash data.
# Count the 24-byte header, each segment header and body, then the
# checksum byte padded to 16 bytes and the validated 32-byte digest.
file(READ plug.bin count OFFSET 1 LIMIT 1 HEX)
math(EXPR segments "0x${count}")
set(end 24)
foreach(index RANGE 1 ${segments})
  math(EXPR offset "${end} + 4")
  file(READ plug.bin length OFFSET ${offset} LIMIT 4 HEX)
  string(REGEX MATCHALL ".." bytes "${length}")
  list(REVERSE bytes)
  list(JOIN bytes "" length)
  math(EXPR end "${end} + 8 + 0x${length}")
endforeach()
math(EXPR expected "((${end} + 16) & ~15) + 32")
if(NOT size EQUAL expected)
  message(FATAL_ERROR "Unexpected application length")
endif()
