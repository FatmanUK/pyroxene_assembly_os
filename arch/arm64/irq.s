// Pyroxene arm64 interrupts: GICv2 (QEMU virt default;
// distributor 0x08000000, cpu interface 0x08010000) and
// the EL1 physical generic timer (PPI 30) at 100 Hz.
// irq_handler is entered from the vector table in trap.s;
// it preserves every register it touches and rearms the
// timer. irq_wait: wfi until 5 ticks, print the TICK line.

	.section .text
	.global irq_init, irq_handler, irq_wait

	.set GICD, 0x08000000
	.set GICC, 0x08010000

irq_init:
	ldr x9, =GICD
	mov w10, #1
	str w10, [x9]		// GICD_CTLR: enable
	mov w10, #(1 << 30)	// PPI 30: EL1 phys timer
	str w10, [x9, #0x100]	// GICD_ISENABLER0
	ldr x9, =GICC
	mov w10, #0xff
	str w10, [x9, #4]	// GICC_PMR: allow all
	mov w10, #1
	str w10, [x9]		// GICC_CTLR: enable
	mrs x10, cntfrq_el0	// timer: 100 Hz
	mov x11, #100
	udiv x10, x10, x11
	ldr x9, =tval
	str x10, [x9]
	msr cntp_tval_el0, x10
	mov x10, #1
	msr cntp_ctl_el0, x10	// enable, IRQ unmasked
	msr daifclr, #2		// unmask IRQ in PSTATE
	ret

irq_handler:
	stp x0, x1, [sp, #-16]!
	stp x9, x10, [sp, #-16]!
	stp x11, x12, [sp, #-16]!
	ldr x9, =GICC
	ldr w0, [x9, #0x0c]	// GICC_IAR: ack
	and w1, w0, #0x3ff
	mov w11, #1023		// spurious: no EOI
	cmp w1, w11
	b.eq 2f
	cmp w1, #30
	b.ne 1f
	ldr x10, =ticks
	ldr x11, [x10]
	add x11, x11, #1
	str x11, [x10]
	ldr x10, =tval		// rearm the timer
	ldr x11, [x10]
	msr cntp_tval_el0, x11
1:
	str w0, [x9, #0x10]	// GICC_EOIR
2:
	ldp x11, x12, [sp], #16
	ldp x9, x10, [sp], #16
	ldp x0, x1, [sp], #16
	eret

irq_wait:			// sleep until 5 ticks passed
	stp x29, x30, [sp, #-16]!
1:
	wfi
	ldr x9, =ticks
	ldr x9, [x9]
	cmp x9, #5
	b.lo 1b
	ldr x0, =t_ok
	bl con_puts
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
t_ok:	.asciz "PYROXENE TICK OK\r\n"

	.section .data
	.balign 8
ticks:	.quad 0
tval:	.quad 0
