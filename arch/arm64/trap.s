// Pyroxene arm64 exceptions.
// EL1 vector table: 16 entries, 128 bytes apart, table
// 2 KiB aligned, installed via VBAR_EL1. Every entry
// funnels into trap_common, which dumps ESR/ELR and
// parks — no recovery this milestone. It runs on the
// existing SP_EL1 stack and never returns.

	.section .text
	.global trap_init

trap_init:
	ldr x0, =vectors
	msr vbar_el1, x0
	isb
	ret

trap_common:
	ldr x0, =t_esr
	bl con_puts
	mrs x0, esr_el1
	bl con_puthex
	ldr x0, =t_elr
	bl con_puts
	mrs x0, elr_el1
	bl con_puthex
	ldr x0, =t_nl
	bl con_puts
1:
	wfe
	b 1b

el0_sync:			// EL0 sync: SVC -> syscall,
	mrs x9, esr_el1		// anything else is a user
	lsr x9, x9, #26		// fault — contained, not
	cmp x9, #0x15		// fatal (EC 0x15: SVC a64)
	b.eq sys_call
	b ufault

// One 128-byte vector slot branching to \h.
.macro VENT h
	.balign 128
	b \h
.endm

	.balign 2048
vectors:
	VENT trap_common	// 0x000 sync, curr EL, SP0
	VENT irq_handler	// 0x080 irq
	VENT trap_common	// 0x100 fiq
	VENT trap_common	// 0x180 serror
	VENT trap_common	// 0x200 sync, curr EL, SPx
	VENT irq_handler	// 0x280 irq (the live one:
	VENT trap_common	// 0x300  SPSel=1 throughout)
	VENT trap_common	// 0x380 serror
	VENT el0_sync		// 0x400 sync, lower EL, a64
	VENT irq_handler	// 0x480 irq
	VENT trap_common	// 0x500 fiq
	VENT trap_common	// 0x580 serror
	VENT trap_common	// 0x600 sync, lower EL, a32
	VENT trap_common	// 0x680 irq
	VENT trap_common	// 0x700 fiq
	VENT trap_common	// 0x780 serror
	.balign 128

	.section .rodata
t_esr:	.asciz "PYROXENE TRAP esr="
t_elr:	.asciz " elr="
t_nl:	.asciz "\r\n"
