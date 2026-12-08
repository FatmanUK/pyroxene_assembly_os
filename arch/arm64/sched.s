// Pyroxene arm64 scheduler: preemptive round robin over
// the generic-timer tick (switch path lives in irq.s).
// Four slots: 0 = main (EL1, captured by the first
// preempting tick), 1 and 2 = EL0 demo tasks, 3 = the
// isolation probe — each in its OWN address space
// (vm_task) running loops from the shared user code page,
// on a pmm'd user stack (SP_EL0) and kernel stack (where
// its 272-byte frame lives: ELR = entry, SPSR = 0 = EL0t
// with IRQs on, x19 = counter selector, x20 = probe
// address, SP_EL0 at offset 264). The switch path
// retargets TTBR0 per task. The tasks advance only via
// svc (wfi would trap at EL0).

	.section .text
	.global sched_init, sched_start, sched_check

sched_init:
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	ldr x9, =task_root	// slot 0: kernel tables
	ldr x10, =l1
	str x10, [x9]
	mov x19, #1		// task A: mark(0)
	ldr x9, =ucode
	ldr x20, [x9]
	mov x21, #0
	bl mktask
	mov x19, #2		// task B: mark(1)
	ldr x9, =ucode
	ldr x20, [x9]
	mov x21, #1
	bl mktask
	mov x19, #3		// task C: probe kernel data
	ldr x9, =ucode_probe
	ldr x20, [x9]
	ldr x21, =ticks
	bl mktask
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

mktask:			// x19 slot, x20 entry, x21 reg
	stp x29, x30, [sp, #-16]!	// seed: build one
	stp x22, x23, [sp, #-16]!	// isolated task
	bl pmm_alloc		// user stack page
	mov x22, x0
	bl vm_task		// own tables -> x0 root
	ldr x9, =task_root
	str x0, [x9, x19, lsl #3]
	bl pmm_alloc		// kernel stack
	add x0, x0, #4096
	mov x1, x20		// entry
	add x2, x22, #4096	// user sp
	mov x3, x21		// x19/x20 seed
	bl seed
	ldr x9, =task_sp
	str x0, [x9, x19, lsl #3]
	ldp x22, x23, [sp], #16
	ldp x29, x30, [sp], #16
	ret

seed:				// x0 ktop, x1 entry, x2 user
	sub x0, x0, #272	// sp, x3 reg seed -> x0 sp
	str x1, [x0, #248]	// ELR_EL1: the task's entry
	str xzr, [x0, #256]	// SPSR: EL0t, IRQs on
	str x2, [x0, #264]	// SP_EL0
	str x3, [x0, #152]	// x19: counter selector
	str x3, [x0, #160]	// x20: probe address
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
	.global sched_on, cur, task_sp, task_root, cnt_a, cnt_b
	.balign 8
sched_on:
	.long 0
	.balign 8
cur:	.long 0
	.balign 8
task_sp:
	.quad 0, 0, 0, 0
task_root:
	.quad 0, 0, 0, 0	// TTBR0 per slot
cnt_a:	.quad 0
cnt_b:	.quad 0
