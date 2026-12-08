// Pyroxene arm64 scheduler: preemptive round robin over
// the generic-timer tick (switch path lives in irq.s).
// Three slots: 0 = main (EL1, captured by the first
// preempting tick), 1 and 2 = EL0 demo tasks running the
// shared loop user_init copied into the EL0 window; each
// gets a pmm_alloc'd user stack (SP_EL0) and kernel stack
// (where its 272-byte frame lives: ELR = loop, SPSR = 0 =
// EL0t with IRQs on, x19 = counter selector, SP_EL0 at
// offset 264). The tasks only mark their counters via
// svc (wfi would trap at EL0).

	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	bl pmm_alloc		// task A: user stack
	add x19, x0, #4096
	bl pmm_alloc		// task A: kernel stack
	add x0, x0, #4096
	mov x2, x19
	mov x3, #0
	bl seed
	ldr x9, =task_sp
	str x0, [x9, #8]
	bl pmm_alloc		// task B: user stack
	add x19, x0, #4096
	bl pmm_alloc		// task B: kernel stack
	add x0, x0, #4096
	mov x2, x19
	mov x3, #1
	bl seed
	ldr x9, =task_sp
	str x0, [x9, #16]
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

seed:				// x0 ktop, x2 user sp,
	sub x0, x0, #272	// x3 mark arg -> x0 sp
	ldr x9, =ucode
	ldr x9, [x9]
	str x9, [x0, #248]	// ELR_EL1: the EL0 loop copy
	str xzr, [x0, #256]	// SPSR: EL0t, IRQs on
	str x2, [x0, #264]	// SP_EL0
	str x3, [x0, #152]	// x19: counter selector
	str xzr, [x0, #240]	// x30
	ret

sched_start:
	ldr x9, =sched_on
	mov w10, #1
	str w10, [x9]
	ret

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
	.global sched_on, cur, task_sp, cnt_a, cnt_b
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
