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

// Full 272-byte frame (34 quads, 16-aligned): x0-x30 at
// 0..240, ELR_EL1 at 248, SPSR_EL1 at 256, SP_EL0 at 264
// — switchable, EL0 tasks included.
irq_handler:
	sub sp, sp, #272
	stp x0, x1, [sp]
	stp x2, x3, [sp, #16]
	stp x4, x5, [sp, #32]
	stp x6, x7, [sp, #48]
	stp x8, x9, [sp, #64]
	stp x10, x11, [sp, #80]
	stp x12, x13, [sp, #96]
	stp x14, x15, [sp, #112]
	stp x16, x17, [sp, #128]
	stp x18, x19, [sp, #144]
	stp x20, x21, [sp, #160]
	stp x22, x23, [sp, #176]
	stp x24, x25, [sp, #192]
	stp x26, x27, [sp, #208]
	stp x28, x29, [sp, #224]
	str x30, [sp, #240]
	mrs x0, elr_el1
	mrs x1, spsr_el1
	stp x0, x1, [sp, #248]
	mrs x0, sp_el0		// EL0 tasks: user stack
	str x0, [sp, #264]
	bl irq_body
	ldp x0, x1, [sp, #248]
	msr elr_el1, x0
	msr spsr_el1, x1
	ldr x0, [sp, #264]
	msr sp_el0, x0
	ldp x2, x3, [sp, #16]
	ldp x4, x5, [sp, #32]
	ldp x6, x7, [sp, #48]
	ldp x8, x9, [sp, #64]
	ldp x10, x11, [sp, #80]
	ldp x12, x13, [sp, #96]
	ldp x14, x15, [sp, #112]
	ldp x16, x17, [sp, #128]
	ldp x18, x19, [sp, #144]
	ldp x20, x21, [sp, #160]
	ldp x22, x23, [sp, #176]
	ldp x24, x25, [sp, #192]
	ldp x26, x27, [sp, #208]
	ldp x28, x29, [sp, #224]
	ldr x30, [sp, #240]
	ldp x0, x1, [sp]
	add sp, sp, #272
	eret

irq_body:			// ack, tick, rearm, switch
	stp x29, x30, [sp, #-16]!
	ldr x9, =GICC
	ldr w0, [x9, #0x0c]	// GICC_IAR: ack
	and w1, w0, #0x3ff
	mov w11, #1023		// spurious: no EOI
	cmp w1, w11
	b.eq 9f
	cmp w1, #30
	b.ne 8f
	ldr x10, =ticks
	ldr x11, [x10]
	add x11, x11, #1
	str x11, [x10]
	ldr x10, =tval		// rearm the timer
	ldr x11, [x10]
	msr cntp_tval_el0, x11
8:
	str w0, [x9, #0x10]	// GICC_EOIR
9:
	ldp x29, x30, [sp], #16
	ldr x9, =sched_on
	ldr w9, [x9]
	cbz w9, 1f
	ldr x9, =cur		// save SP, pick next slot
	ldr w10, [x9]
	ldr x11, =task_sp
	mov x12, sp
	str x12, [x11, x10, lsl #3]
	add w10, w10, #1
	cmp w10, #4
	b.lo 2f
	mov w10, #0
2:
	str w10, [x9]
	ldr x12, =task_root	// its address space
	ldr x13, [x12, x10, lsl #3]
	msr ttbr0_el1, x13
	isb
	tlbi vmalle1		// no ASIDs yet: flush
	dsb ish
	isb
	ldr x12, [x11, x10, lsl #3]
	mov sp, x12
1:
	ret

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
	.global ticks
	.balign 8
ticks:	.quad 0
tval:	.quad 0
