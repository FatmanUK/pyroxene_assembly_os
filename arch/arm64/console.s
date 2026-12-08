// Pyroxene arm64 console: PL011 UART backend (QEMU virt,
// data register 0x09000000; no init needed under QEMU —
// real-hardware bring-up is future work).
// Convention: con_putc char in w0; con_puts string in x0;
// con_puthex value in x0, 16 digits, leading zeros kept.
// All con_* may clobber x0 and x9-x15; they preserve
// x19-x29 and the stack.

	.section .text
	.global con_init, con_putc, con_puts, con_puthex
	.global con_getc

con_init:
	ret

con_putc:			// char in w0
	ldr x9, =0x09000000
	str w0, [x9]
	ret

con_puts:			// x0 -> NUL-terminated
	stp x29, x30, [sp, #-16]!
	mov x10, x0
1:
	ldrb w0, [x10], #1
	cbz w0, 2f
	bl con_putc
	b 1b
2:
	ldp x29, x30, [sp], #16
	ret

con_getc:			// polled RX -> char in w0
	ldr x9, =0x09000000
1:
	ldr w10, [x9, #0x18]	// PL011 FR
	tbnz w10, #4, 1b	// RXFE: empty
	ldr w0, [x9]		// DR
	and w0, w0, #0xff
	ret

con_puthex:			// x0 value, 16 hex digits
	stp x29, x30, [sp, #-16]!
	mov x11, x0
	mov x12, #16
	ldr x14, =hexdig
1:
	ror x11, x11, #60	// rotate left by 4
	and x13, x11, #0xf
	ldrb w0, [x14, x13]
	bl con_putc
	subs x12, x12, #1
	b.ne 1b
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
hexdig:	.ascii "0123456789abcdef"
