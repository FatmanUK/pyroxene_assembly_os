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

	.balign 2048
vectors:
	.rept 16
	b trap_common
	.balign 128
	.endr

	.section .rodata
t_esr:	.asciz "PYROXENE TRAP esr="
t_elr:	.asciz " elr="
t_nl:	.asciz "\r\n"
