// Pyroxene arm64 scheduler: preemptive round robin over
// the generic-timer tick (switch path lives in irq.s).
// Three slots: 0 = main (captured by the first preempting
// tick), 1 and 2 = demo tasks on pmm_alloc'd stacks. A
// seeded stack holds the 272-byte frame irq_handler
// restores; only ELR (entry), SPSR (EL1h, IRQs on) and
// x30 matter.

	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	stp x29, x30, [sp, #-16]!
	bl pmm_alloc
	add x0, x0, #4096	// stack top
	ldr x1, =task_a
	bl seed
	ldr x9, =task_sp
	str x0, [x9, #8]
	bl pmm_alloc
	add x0, x0, #4096
	ldr x1, =task_b
	bl seed
	ldr x9, =task_sp
	str x0, [x9, #16]
	ldp x29, x30, [sp], #16
	ret

seed:				// x0 top, x1 entry -> x0 sp
	sub x0, x0, #272
	str x1, [x0, #248]	// ELR_EL1: task entry
	mov x2, #0x305		// SPSR: EL1h, only D+A masked
	str x2, [x0, #256]
	str xzr, [x0, #240]	// x30
	ret

sched_start:
	ldr x9, =sched_on
	mov w10, #1
	str w10, [x9]
	ret

task_a:
1:
	ldr x9, =cnt_a
	ldr x10, [x9]
	add x10, x10, #1
	str x10, [x9]
	wfi
	b 1b

task_b:
1:
	ldr x9, =cnt_b
	ldr x10, [x9]
	add x10, x10, #1
	str x10, [x9]
	wfi
	b 1b

sched_check:			// 20 ticks, both tasks ran?
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x9, =ticks
	ldr x19, [x9]
	add x19, x19, #20
1:
	wfi
	ldr x9, =ticks
	ldr x10, [x9]
	cmp x10, x19
	b.lo 1b
	ldr x9, =cnt_a
	ldr x10, [x9]
	cbz x10, 2f
	ldr x9, =cnt_b
	ldr x10, [x9]
	cbz x10, 2f
	ldr x0, =s_ok
	bl con_puts
2:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
s_ok:	.asciz "PYROXENE SCHED OK\r\n"

	.section .data
	.global sched_on, cur, task_sp
	.balign 8
sched_on:
	.long 0
	.balign 8
cur:	.long 0
	.balign 8
task_sp:
	.quad 0, 0, 0
cnt_a:	.quad 0
cnt_b:	.quad 0
