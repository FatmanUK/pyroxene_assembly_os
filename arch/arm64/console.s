// Pyroxene arm64 console: PL011 UART backend (QEMU virt,
// base 0x09000000). con_init programs the UART for real
// hardware: 115200 8N1 with FIFOs, assuming the 24 MHz
// UARTCLK QEMU virt provides (a real board's clock may
// differ; read it from the DTB when real hardware lands).
// con_putc waits for FIFO space (QEMU never fills it).
// Convention: con_putc char in w0; con_puts string in x0;
// con_puthex value in x0, 16 digits, leading zeros kept.
// All con_* may clobber x0 and x9-x15; they preserve
// x19-x29 and the stack.

	.section .text
	.global con_init, con_putc, con_puts, con_puthex
	.global con_getc, con_lock, con_unlock

con_lock:			// MP print lock: take only
	ldr x9, =conlk		// with IRQs off (a preempted
1:				// holder deadlocks spinners).
	ldaxr w10, [x9]		// Clobbers x9-x11.
	cbnz w10, 1b
	mov w10, #1
	stxr w11, w10, [x9]
	cbnz w11, 1b
	ret

con_unlock:
	ldr x9, =conlk
	stlr wzr, [x9]
	ret

con_init:
	ldr x9, =0x09000000
1:
	ldr w10, [x9, #0x18]	// FR: drain while BUSY
	tbnz w10, #3, 1b
	str wzr, [x9, #0x30]	// CR: disable
	mov w10, #13		// 24 MHz / (16 * 115200)
	str w10, [x9, #0x24]	// IBRD
	mov w10, #1		// frac: 0.0208 * 64 + 0.5
	str w10, [x9, #0x28]	// FBRD
	mov w10, #0x70		// LCRH: 8N1, FIFO enable
	str w10, [x9, #0x2c]
	mov w10, #0x301		// CR: UARTEN | TXE | RXE
	str w10, [x9, #0x30]
	ret

con_putc:			// char in w0; x15 scratch —
	ldr x9, =0x09000000	// x10-x14 belong to the
1:				// string/hex callers
	ldr w15, [x9, #0x18]	// FR: wait while TXFF
	tbnz w15, #5, 1b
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

	.section .data
	.balign 4
conlk:	.long 0
