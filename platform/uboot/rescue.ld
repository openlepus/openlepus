/* SPDX-License-Identifier: Apache-2.0 */
ENTRY(rescue_entry)
SECTIONS
{
  . = 0x60000000;
  .text : { KEEP(*(.text.entry)) *(.text .text.*) }
  .rodata : { *(.rodata .rodata.*) }
  .data : { *(.data .data.*) *(.data.rel.ro .data.rel.ro.*) *(.got .got.*) }
  .bss (NOLOAD) : ALIGN(16) {
    __bss_start = .;
    *(.bss .bss.* COMMON)
    __bss_end = .;
  }
  /DISCARD/ : { *(.comment .note* .eh_frame*) }
  ASSERT(. <= 0x60800000, "standalone Rescue exceeds its reserved RAM")
}
