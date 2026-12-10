// Pyroxene arm64 interrupts: GICv2 or GICv3, the DTB
// decides (fdt.s: gic_v3 + bases in .data, so secondaries
// read them safely after their MMU replay). v2 drives the
// MMIO CPU interface; v3 wakes this CPU's redistributor
// (gicr_base + MPIDR*0x20000, SGI frame at +0x10000) and
// uses the ICC system registers, written as explicit
// S3_0_* encodings so the assembler needs no GIC feature.
// EL1 physical generic timer (PPI 30) at 100 Hz.
// irq_handler is entered from the vector table in trap.s;
// it preserves every register it touches and rearms the
// timer. irq_wait: wfi until 5 ticks, print the TICK line.
// UART RX (M36): the PL011 SPI (uart_irq, DTB-parsed) is
// routed to the BSP by gic_spi — v3 needs GICD_IGROUPR1
// FIRST (SPIs default to group 0, the M27 trap) then
// ISENABLER1 + IROUTER=0; v2 ISENABLER1 + ITARGETSR byte.
// Only INTID 30 ever reaches sched_pick: the UART INTID
// drains into the console ring and returns on the same
// frame, as does any unknown INTID.

	.section .text
	.global irq_init, irq_handler, irq_wait, irq_resume

irq_init:
	stp x29, x30, [sp, #-16]!
	ldr x9, =gic_v3
	ldr w9, [x9]
	cbz w9, 1f
	bl gic3_init
	b 2f
1:
	bl gic2_init
2:
	bl gic_spi		// UART RX -> the BSP
	mrs x10, cntfrq_el0	// timer: 100 Hz
	mov x11, #100
	udiv x10, x10, x11
	ldr x9, =tval
	str x10, [x9]
	msr cntp_tval_el0, x10
	mov x10, #1
	msr cntp_ctl_el0, x10	// enable, IRQ unmasked
	msr daifclr, #2		// unmask IRQ in PSTATE
	ldp x29, x30, [sp], #16
	ret

gic2_init:			// MMIO distributor + CPU IF
	ldr x9, =gicd_base
	ldr x9, [x9]
	mov w10, #1
	str w10, [x9]		// GICD_CTLR: enable
	mov w10, #(1 << 30)	// PPI 30: EL1 phys timer
	str w10, [x9, #0x100]	// GICD_ISENABLER0
	ldr x9, =gicc_base
	ldr x9, [x9]
	mov w10, #0xff
	str w10, [x9, #4]	// GICC_PMR: allow all
	mov w10, #1
	str w10, [x9]		// GICC_CTLR: enable
	ret

gic3_init:	// distributor (idempotent), this CPU's
	ldr x9, =gicd_base	// redistributor, ICC sysregs
	ldr x9, [x9]
	mov w10, #0x12		// GICD_CTLR: ARE | EnableGrp1
	str w10, [x9]		// (single security state)
	ldr x9, =gicr_base
	ldr x9, [x9]
	mrs x10, mpidr_el1	// this CPU's GICR frame
	and x10, x10, #0xff
	lsl x10, x10, #17	// 0x20000 per CPU
	add x9, x9, x10
	ldr w10, [x9, #0x14]	// GICR_WAKER: clear
	bic w10, w10, #2	// ProcessorSleep, then wait
	str w10, [x9, #0x14]	// for ChildrenAsleep
1:
	ldr w10, [x9, #0x14]
	tbnz w10, #2, 1b
	mov w11, #0x10000	// the SGI frame
	add x11, x9, x11
	mov w10, #-1		// SGIs/PPIs default to group
	str w10, [x11, #0x80]	// 0, which IGRPEN1/IAR1 never
	mov w10, #(1 << 30)	// sees: GICR_IGROUPR0 makes
	str w10, [x11, #0x100]	// them group 1, THEN enable
				// PPI 30 (GICR_ISENABLER0)
	mrs x10, S3_0_C12_C12_5	// ICC_SRE_EL1: sysreg IF on
	orr x10, x10, #1
	msr S3_0_C12_C12_5, x10
	isb
	mov x10, #0xff
	msr S3_0_C4_C6_0, x10	// ICC_PMR_EL1: allow all
	mov x10, #1
	msr S3_0_C12_C12_7, x10	// ICC_IGRPEN1_EL1: enable
	isb
	ret

gic_spi:	// the UART SPI (uart_irq): group, target
	ldr x9, =gicd_base	// the BSP, enable; idempotent
	ldr x9, [x9]		// (secondaries replay it)
	ldr x11, =uart_irq
	ldr w11, [x11]
	sub w12, w11, #32
	mov w10, #1
	lsl w10, w10, w12
	ldr x13, =gic_v3
	ldr w13, [x13]
	cbz w13, 1f
	ldr w13, [x9, #0x84]	// v3: SPIs default to group
	orr w13, w13, w10	// 0, which IAR1 never sees
	str w13, [x9, #0x84]	// (the M27 trap) — group 1
	str w10, [x9, #0x104]	// GICD_ISENABLER1 bit
	add x12, x9, x11, lsl #3
	add x12, x12, #0x6000	// GICD_IROUTER[irq]:
	str xzr, [x12]		// Aff 0.0.0.0 = the BSP
	ret
1:
	str w10, [x9, #0x104]	// v2: GICD_ISENABLER1 bit
	add x12, x9, x11
	add x12, x12, #0x800	// GICD_ITARGETSR[irq] byte:
	mov w10, #1		// CPU interface 0
	strb w10, [x12]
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
irq_resume:			// also ufault's exit: restore
	ldp x0, x1, [sp, #248]	// the picked frame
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

irq_body:	// ack, dispatch, EOI; ONLY the timer
	stp x29, x30, [sp, #-16]!	// reschedules
	ldr x9, =gic_v3
	ldr w9, [x9]
	cbz w9, 10f
	mrs x0, S3_0_C12_C12_0	// ICC_IAR1_EL1: ack
	b 11f
10:
	ldr x9, =gicc_base
	ldr x9, [x9]
	ldr w0, [x9, #0x0c]	// GICC_IAR: ack
11:
	and w1, w0, #0x3ff
	mov w11, #1023		// spurious: no EOI, no pick
	cmp w1, w11
	b.eq 1f
	cmp w1, #30
	b.eq 5f
	ldr x10, =uart_irq	// the UART SPI: drain into
	ldr w10, [x10]		// the console ring, resume
	cmp w1, w10		// the same frame (so does
	b.ne 8f			// any unknown INTID)
	bl rx_drain
8:
	bl gic_eoi
1:
	ldp x29, x30, [sp], #16
	ret
5:
	mrs x10, mpidr_el1	// only the BSP counts time
	and x10, x10, #0xff
	cbnz x10, 7f
	ldr x10, =ticks
	ldr x11, [x10]
	add x11, x11, #1
	str x11, [x10]
7:
	ldr x10, =tval		// rearm this CPU's timer
	ldr x11, [x10]
	msr cntp_tval_el0, x11
	bl gic_eoi
	ldp x29, x30, [sp], #16
	ldr x9, =sched_on
	ldr w9, [x9]
	cbz w9, 2f
	b sched_pick		// stack-free; switches SP and
2:				// returns to irq_handler
	ret

gic_eoi:	// complete the IAR value in x0
	ldr x9, =gic_v3
	ldr w9, [x9]
	cbz w9, 1f
	msr S3_0_C12_C12_1, x0	// ICC_EOIR1_EL1
	ret
1:
	ldr x9, =gicc_base
	ldr x9, [x9]
	str w0, [x9, #0x10]	// GICC_EOIR
	ret

rx_drain:	// PL011 FIFO -> ring (full ring drops);
	ldr x9, =uart_base	// preserves x0 (the IAR).
	ldr x9, [x9]
	mov w10, #0x50		// ICR first: a byte landing
	str w10, [x9, #0x44]	// after the drain re-raises
	ldr x11, =rxbuf
1:
	ldr w10, [x9, #0x18]	// FR: RXFE?
	tbnz w10, #4, 2f
	ldr w10, [x9]		// DR
	ldr x12, =rxhd
	ldr w13, [x12]
	add w14, w13, #1
	and w14, w14, #255
	ldr x15, =rxtl
	ldr w15, [x15]
	cmp w14, w15		// full: drop the byte
	b.eq 1b
	strb w10, [x11, x13]
	stlr w14, [x12]		// release: data before index
	b 1b
2:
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
