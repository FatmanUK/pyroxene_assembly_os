// Pyroxene arm64 scheduler: SMP round robin — every CPU
// (BSP and secondaries) runs sched_pick from its own
// generic-timer tick, serialised by a spinlock over one
// global slot table. Seven slots: 0 = main (EL1, captured
// by the first preempting tick), 1 and 2 = EL0 demo
// tasks, 3 = the isolation probe, 4-6 = the secondaries'
// idle contexts (each captured by that CPU's first tick).
// Slot states FREE(0)/READY(1)/RUNNING(2) keep two CPUs
// off one frame; tasks migrate freely. User tasks each
// live in their OWN address space (vm_task), on a pmm'd
// user stack (SP_EL0) and kernel stack (where the
// 272-byte frame lives: ELR = entry, SPSR = 0 = EL0t with
// IRQs on, x19 = counter selector, x20 = probe address,
// SP_EL0 at offset 264). sched_pick retargets TTBR0 per
// task. mp_check proves the MP part: sys_mark records
// each marking CPU in cpu_mask; all CPUs must run user
// code. The tasks advance only via svc.

	.section .text
	.global sched_init, sched_start, sched_check
	.global sched_pick, mp_check

sched_init:
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	ldr x9, =task_root	// kernel tables for slot 0
	ldr x10, =l1		// and the idle slots
	str x10, [x9]
	str x10, [x9, #32]
	str x10, [x9, #40]
	str x10, [x9, #48]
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
	ldr x9, =state		// slot 0 RUNNING (BSP), the
	mov w10, #2		// tasks READY, one RUNNING
	str w10, [x9]		// idle slot per secondary
	mov w10, #1
	str w10, [x9, #4]
	str w10, [x9, #8]
	str w10, [x9, #12]
	ldr x11, =cpu_count
	ldr w11, [x11]
	ldr x14, =cur
	mov w12, #1
1:
	cmp w12, w11
	b.hs 2f
	add w13, w12, #3	// CPU n idles in slot 3+n
	mov w10, #2
	str w10, [x9, w13, uxtw #2]
	str w13, [x14, w12, uxtw #2]
	add w12, w12, #1
	b 1b
2:
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

// Runs on the tick path with NO stack use (it switches SP
// itself): old sp is the frame base. Takes slock, drops it
// only after SP points at the new frame — another CPU may
// resume the old slot the moment it unlocks.
sched_pick:
	mrs x1, mpidr_el1
	and x1, x1, #0xff
	ldr x9, =slock
1:
	ldaxr w10, [x9]
	cbnz w10, 1b
	mov w10, #1
	stxr w11, w10, [x9]
	cbnz w11, 1b
	ldr x2, =cur
	ldr w3, [x2, x1, lsl #2]	// current slot:
	ldr x4, =task_sp		// save + READY
	mov x5, sp
	str x5, [x4, x3, lsl #3]
	ldr x6, =state
	mov w7, #1
	str w7, [x6, x3, lsl #2]
2:
	add w3, w3, #1		// scan for the next READY
	cmp w3, #7		// (terminates: ours is READY)
	b.lo 3f
	mov w3, #0
3:
	ldr w7, [x6, x3, lsl #2]
	cmp w7, #1
	b.ne 2b
	mov w7, #2		// RUNNING
	str w7, [x6, x3, lsl #2]
	str w3, [x2, x1, lsl #2]
	ldr x4, =task_root	// its address space: the TTBR
	ldr x5, [x4, x3, lsl #3]	// carries the ASID, so
	msr ttbr0_el1, x5	// no flush — user entries are
	isb			// tagged, kernel ones global
	ldr x4, =task_sp
	ldr x5, [x4, x3, lsl #3]
	mov sp, x5
	stlr wzr, [x9]		// off the old stack: unlock
	ret

mktask:			// x19 slot, x20 entry, x21 reg
	stp x29, x30, [sp, #-16]!	// seed: build one
	stp x22, x23, [sp, #-16]!	// isolated task
	bl pmm_alloc		// user stack page
	mov x22, x0
	bl vm_task		// own tables -> x0 root
	orr x0, x0, x19, lsl #48 // ASID = slot (TCR.A1=0)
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
	msr daifset, #2		// print under the MP lock
	bl con_lock
	ldr x0, =s_ok
	bl con_puts
	bl con_unlock
	msr daifclr, #2
2:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

mp_check:			// every CPU ran user code?
	stp x29, x30, [sp, #-16]!	// (<= 100 ticks'
	stp x19, x20, [sp, #-16]!	// grace)
	ldr x9, =ticks
	ldr x19, [x9]
	add x19, x19, #100
	ldr x9, =cpu_count
	ldr w20, [x9]
	mov w10, #1
	lsl w20, w10, w20
	sub w20, w20, #1	// wanted mask
1:
	wfi
	ldr x9, =cpu_mask
	ldr w10, [x9]
	and w10, w10, w20
	cmp w10, w20
	b.eq 2f
	ldr x9, =ticks
	ldr x10, [x9]
	cmp x10, x19
	b.lo 1b
2:
	bl mp_print
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

mp_print:			// "PYROXENE MP x<n> OK"
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	ldr x9, =cpu_mask
	ldr w10, [x9]
	mov w19, #0		// popcount -> digit
1:
	cbz w10, 2f
	and w11, w10, #1
	add w19, w19, w11
	lsr w10, w10, #1
	b 1b
2:
	add w19, w19, #'0'
	msr daifset, #2		// print under the MP lock
	bl con_lock
	ldr x0, =s_mp
	bl con_puts
	mov w0, w19
	bl con_putc
	ldr x0, =s_mpok
	bl con_puts
	bl con_unlock
	msr daifclr, #2
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
s_ok:	.asciz "PYROXENE SCHED OK\r\n"
s_mp:	.asciz "PYROXENE MP x"
s_mpok:	.asciz " OK\r\n"

	.section .data
	.global sched_on, cur, task_sp, task_root, cnt_a, cnt_b
	.global cpu_mask, slock, state
	.balign 8
sched_on:
	.long 0
	.balign 8
cur:	.long 0, 0, 0, 0	// per-CPU current slot
	.balign 8
task_sp:
	.quad 0, 0, 0, 0, 0, 0, 0
task_root:
	.quad 0, 0, 0, 0, 0, 0, 0	// TTBR0|ASID per slot
state:	.long 0, 0, 0, 0, 0, 0, 0	// FREE/READY/RUNNING
slock:	.long 0			// guards all of the above
cpu_mask:
	.long 0			// CPUs seen marking user code
	.balign 8		// exclusives fault unaligned
cnt_a:	.quad 0
cnt_b:	.quad 0
