// SPDX-License-Identifier: Apache-2.0
.section .text.entry,"ax"
.global rescue_entry
.type rescue_entry,%function
rescue_entry:
	stp	x18, x30, [sp, #-16]!
	adrp	x2, rescue_gd
	str	x18, [x2, :lo12:rescue_gd]
	bl	rescue_start
	ldp	x18, x30, [sp], #16
	ret
.size rescue_entry, .-rescue_entry

// Each firmware callback expects U-Boot's global-data register in x18.
.section .text.rescue_call,"ax"
.global rescue_call
.type rescue_call,%function
rescue_call:
	stp	x18, x30, [sp, #-16]!
	adrp	x18, rescue_gd
	ldr	x18, [x18, :lo12:rescue_gd]
	mov	x3, x0
	mov	x0, x1
	mov	x1, x2
	blr	x3
	ldp	x18, x30, [sp], #16
	ret
.size rescue_call, .-rescue_call

// The C startup clears .bss; this saved value must live outside it.
.data
.balign 8
rescue_gd:
	.xword 0
