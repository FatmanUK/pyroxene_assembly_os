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
// RX is interrupt-fed (M36): rx_drain (irq.s, the UART
// SPI is routed to the BSP) fills a 256-byte SPSC ring;
// con_getc is the consumer on whichever CPU runs the
// shell — the ISR owns rxhd (stlr), the consumer owns
// rxtl (ldar on rxhd pairs with it).

	.section .text
	.global con_init, con_putc, con_puts, con_puthex
	.global con_getc, con_lock, con_unlock
	.global rxbuf, rxhd, rxtl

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
	mov w10, #0x7ff		// ICR: clear stale ints
	str w10, [x9, #0x44]
	mov w10, #0x50		// IMSC: RXIM|RTIM (timeout
	str w10, [x9, #0x38]	// covers sub-trigger bytes
				// on real FIFOs)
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

con_getc:	// IRQ-fed RX ring -> char in w0; the
	stp x29, x30, [sp, #-16]!	// one-shot RX OK
	ldr x9, =rxhd		// line proves the path
	ldr x10, =rxtl
1:
	ldar w11, [x9]		// acquire: index before data
	ldr w12, [x10]
	cmp w11, w12
	b.ne 2f
	wfi			// nothing yet: sleep a tick
	b 1b
2:
	ldr x11, =rxbuf
	ldrb w0, [x11, x12]
	add w12, w12, #1
	and w12, w12, #255
	str w12, [x10]
	ldr x9, =rxmsg
	ldr w10, [x9]
	cbnz w10, 3f
	mov w10, #1
	str w10, [x9]
	stp x0, x1, [sp, #-16]!	// one-shot proof line
	msr daifset, #2
	bl con_lock
	ldr x0, =s_rx
	bl con_puts
	bl con_unlock
	msr daifclr, #2
	ldp x0, x1, [sp], #16
3:
	ldp x29, x30, [sp], #16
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
s_rx:	.asciz "PYROXENE RX OK\r\n"

	.section .data
	.balign 4
conlk:	.long 0
rxhd:	.long 0			// ISR writes (BSP only)
rxtl:	.long 0			// consumer owns
rxmsg:	.long 0

	.section .bss
rxbuf:	.skip 256
