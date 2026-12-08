// Pyroxene arm64 console: PL011 UART backend. The base and
// UARTCLK come from the DTB (fdt.s: uart_base/uart_clk,
// QEMU virt defaults preset for DTB-less debug boots).
// con_init programs the UART for real hardware: 115200 8N1
// with FIFOs, divisor computed from the discovered clock.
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
	ldr x9, =uart_base
	ldr x9, [x9]
1:
	ldr w10, [x9, #0x18]	// FR: drain while BUSY
	tbnz w10, #3, 1b
	str wzr, [x9, #0x30]	// CR: disable
	ldr x10, =uart_clk	// divisor = clk/(16*115200);
	ldr x10, [x10]		// 24 MHz -> IBRD 13 FBRD 1
	ldr x11, =1843200
	udiv x12, x10, x11
	str w12, [x9, #0x24]	// IBRD = clk / 1843200
	msub x13, x12, x11, x10	// remainder
	lsl x13, x13, #6	// FBRD = (rem * 64 +
	add x13, x13, x11, lsr #1	// div/2) / div
	udiv x13, x13, x11
	str w13, [x9, #0x28]
	mov w10, #0x70		// LCRH: 8N1, FIFO enable
	str w10, [x9, #0x2c]
	mov w10, #0x301		// CR: UARTEN | TXE | RXE
	str w10, [x9, #0x30]
	ret

con_putc:			// char in w0; x15 scratch —
	ldr x9, =uart_base	// x10-x14 belong to the
	ldr x9, [x9]		// string/hex callers
1:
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
	ldr x9, =uart_base
	ldr x9, [x9]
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
