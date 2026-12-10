// Pyroxene arm64 user mode. user_load copies the position-
// independent task loops into one pmm page that vm_task
// maps EL0-RO+exec into each task's own address space (an
// EL0-writable page would be EL1-PXN by the VMSAv8 rule;
// read-only code dodges it entirely). svc #0 from EL0
// arrives via trap.s el0_sync -> sys_call; any other EL0
// exception lands in ufault, which prints the ISOL line
// once and parks the task at EL1 — the kernel and the
// other tasks keep running. ABI: nr x8, arg x0;
// 1=getticks -> x0, 2=mark(n), 3=exit (the task dies via
// udie), 4=sleep(n) (lazy: the task parks at its next
// tick), 5=send(dst, val x1) -> 0/1, 6=recv -> msg or 0
// (lazy park, woken only by send), 7=putc(ch) -> 0;
// syscalls clobber x9-x15.
// mark increments cnt_a/cnt_b and prints the USER line
// once both are nonzero.

	.section .text
	.global user_load, sys_call, ufault
	.global ucode, ucode_probe, ucode_exit, ucode_sleep
	.global ucode_recv, ksend, ucache

user_load:			// task loops -> one pmm page
	stp x29, x30, [sp, #-16]!
	bl pmm_alloc
	ldr x9, =ucode
	str x0, [x9]
	add x10, x0, #(uprobe - uloop)
	ldr x9, =ucode_probe
	str x10, [x9]
	add x10, x0, #(uexit - uloop)
	ldr x9, =ucode_exit
	str x10, [x9]
	add x10, x0, #(usleep - uloop)
	ldr x9, =ucode_sleep
	str x10, [x9]
	add x10, x0, #(urecv - uloop)
	ldr x9, =ucode_recv
	str x10, [x9]
	mov x11, x0
	ldr x9, =uloop
	ldr x10, =uloop_end
1:
	ldr x12, [x9], #8
	str x12, [x11], #8
	cmp x9, x10
	b.lo 1b
	sub x1, x11, x0		// D/I coherence for new code
	bl ucache
	ldp x29, x30, [sp], #16
	ret

ucache:		// x0 base, x1 len: make freshly copied
	add x10, x0, x1	// code D/I-coherent before it runs
1:			// (clean lines to PoU, drop stale
	dc cvau, x0	// I-side). Clobbers x0, x10.
	add x0, x0, #64
	cmp x0, x10
	b.lo 1b
	dsb ish
	ic iallu
	dsb ish
	isb
	ret

// Task loops, copied to the shared user code page:
// PC-relative only. x19 (seeded) selects the counter to
// mark; x20 (seeded) is the kernel address uprobe reads —
// that read must fault into ufault, proving isolation.
uloop:
	mov x8, #1		// getticks
	svc #0
	mov x8, #2		// mark(x19)
	mov x0, x19
	svc #0
	b uloop
uprobe:
	ldr x0, [x20]
	b uprobe
uexit:
	mov x8, #2		// mark(x19) once, then die
	mov x0, x19		// voluntarily
	svc #0
	mov x8, #3		// exit
	svc #0
	b uexit
usleep:
	mov x8, #2		// mark(x19) each wake,
	mov x0, x19		// park 20 ticks between
	svc #0
	mov x8, #4		// sleep
	mov x0, #20
	svc #0
	b usleep
urecv:
	mov x8, #6		// recv: 0 = nothing yet
	svc #0
	cbz x0, urecv
	cmp x0, x19		// the seeded magic?
	b.ne urecv
	mov x8, #3		// got it: die voluntarily
	svc #0
	b urecv
uloop_end:

ufault:				// EL0 fault: contain it — the
	ldr x9, =isolf		// task dies here. IRQs are
1:				// masked (exception entry).
	ldaxr w10, [x9]
	cbnz w10, 2f
	mov w10, #1
	stxr w11, w10, [x9]
	cbnz w11, 1b
	bl con_lock
	ldr x0, =i_ok
	bl con_puts
	bl con_unlock
2:
	b udie

udie:				// the current task dies: slot
	ldr x30, =irq_resume	// -> ZOMBIE; resume the picked
	b sched_exit		// frame. This kstack is
				// abandoned for the reaper

sys_call:			// on the task's kernel stack
	cmp x8, #1		// (SP_EL1); IRQs masked
	b.ne 1f
	ldr x9, =ticks
	ldr x0, [x9]
	eret
1:
	cmp x8, #2
	b.ne 2f
	b sys_mark
2:
	cmp x8, #3
	b.ne 3f
	b udie			// exit: never returns
3:
	cmp x8, #4
	b.ne 4f
	b sys_sleep
4:
	cmp x8, #5
	b.ne 5f
	b sys_send
5:
	cmp x8, #6
	b.ne 6f
	b sys_recv
6:
	cmp x8, #7
	b.ne 7f
	b sys_putc
7:
	eret

sys_sleep:	// x0 ticks: LAZY — store the wake tick
	mrs x12, mpidr_el1	// and the park-me flag; the
	and x12, x12, #0xff	// task parks at its NEXT
	ldr x9, =cur		// tick (only the tick path
	ldr w12, [x9, x12, lsl #2]	// builds a frame)
	ldr x9, =ticks
	ldr x10, [x9]
	add x10, x10, x0
	ldr x9, =twake
	str x10, [x9, x12, lsl #3]
	ldr x9, =wantw
	mov w10, #1
	str w10, [x9, x12, lsl #2]
	eret

send_do:	// x0 slot 1-3, x1 value -> w0 0 ok / 1
	stp x29, x30, [sp, #-16]!	// err. IRQs must be
	mov x13, x0		// off; takes slock.
	mov x14, x1
	bl slot_lock
	mov w0, #1
	cmp x13, #1		// a user task slot?
	b.lo 2f
	cmp x13, #3
	b.hi 2f
	ldr x9, =state		// and a live one?
	ldr w10, [x9, x13, lsl #2]
	cbz w10, 2f		// FREE
	cmp w10, #3		// ZOMBIE
	b.eq 2f
	ldr x9, =mfull
	ldr w10, [x9, x13, lsl #2]
	cbnz w10, 2f		// still undelivered: busy
	ldr x11, =mbox
	str x14, [x11, x13, lsl #3]
	mov w10, #1
	str w10, [x9, x13, lsl #2]
	ldr x9, =twake		// wake a parked receiver:
	str xzr, [x9, x13, lsl #3]	// its WAITING
	mov w0, #0		// expires now
2:
	ldr x9, =slock
	stlr wzr, [x9]
	ldp x29, x30, [sp], #16
	ret

ksend:		// x0 slot, x1 value -> w0 0/1; BSP main
	stp x29, x30, [sp, #-16]!	// thread (shell /
	msr daifset, #2			// ipc_check)
	bl send_do
	msr daifclr, #2
	ldp x29, x30, [sp], #16
	ret

sys_send:	// x0 dst, x1 value -> w0 (IRQs masked)
	stp x29, x30, [sp, #-16]!
	bl send_do
	ldp x29, x30, [sp], #16
	eret

sys_putc:	// putc(w0) -> 0: one char under the
	stp x29, x30, [sp, #-16]!	// console lock —
	stp x19, x20, [sp, #-16]!	// legal because svc
	mov w19, w0		// entry masks IRQs (the
	bl con_lock		// con_lock rule); the char
	mov w0, w19		// waits in a preserved reg
	bl con_putc		// (con_* clobber x9-x15)
	bl con_unlock
	mov x0, #0
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	eret

sys_recv:	// -> x0 message, or 0 = nothing yet (the
	stp x29, x30, [sp, #-16]!	// task parks at its
	mrs x12, mpidr_el1	// next tick; only send
	and x12, x12, #0xff	// wakes it)
	ldr x9, =cur
	ldr w12, [x9, x12, lsl #2]
	bl slot_lock		// IRQs are masked (svc)
	ldr x9, =mfull
	ldr w10, [x9, x12, lsl #2]
	cbz w10, 1f
	str wzr, [x9, x12, lsl #2]	// take the message
	ldr x9, =wantw
	str wzr, [x9, x12, lsl #2]	// no stale park
	ldr x9, =mbox
	ldr x0, [x9, x12, lsl #3]
	b 2f
1:
	ldr x9, =wantw		// park at the next tick
	mov w10, #1
	str w10, [x9, x12, lsl #2]
	ldr x9, =twake
	mov x10, #-1		// MAX: only send wakes
	str x10, [x9, x12, lsl #3]
	mov x0, #0
2:
	ldr x9, =slock
	stlr wzr, [x9]
	ldp x29, x30, [sp], #16
	eret

sys_mark:		// x0: 0 -> cnt_a, 1 -> cnt_b,
			// else cnt_c
	stp x29, x30, [sp, #-16]!
	mrs x12, mpidr_el1	// record this CPU in the MP
	and x12, x12, #0xff	// mask
	mov w13, #1
	lsl w13, w13, w12
	ldr x9, =cpu_mask
1:
	ldxr w10, [x9]
	orr w10, w10, w13
	stxr w11, w10, [x9]
	cbnz w11, 1b
	cbnz x0, 2f
	ldr x9, =cnt_a
	b 3f
2:
	cmp x0, #1
	b.ne 5f
	ldr x9, =cnt_b
	b 3f
5:
	ldr x9, =cnt_c		// the respawned task
3:
	ldxr x10, [x9]		// atomic: any CPU may mark
	add x10, x10, #1
	stxr w11, x10, [x9]
	cbnz w11, 3b
	ldr x9, =cnt_a
	ldr x10, [x9]
	cbz x10, 6f
	ldr x9, =cnt_b
	ldr x10, [x9]
	cbz x10, 6f
	ldr x9, =umsg		// claim the one-time print
4:
	ldaxr w10, [x9]
	cbnz w10, 6f
	mov w10, #1
	stxr w11, w10, [x9]
	cbnz w11, 4b
	bl con_lock		// IRQs are off (exception)
	ldr x0, =u_ok
	bl con_puts
	bl con_unlock
6:
	ldp x29, x30, [sp], #16
	eret

	.section .rodata
u_ok:	.asciz "PYROXENE USER OK\r\n"
i_ok:	.asciz "PYROXENE ISOL OK\r\n"

	.section .data
	.balign 8
ucode:	.quad 0
ucode_probe:
	.quad 0
ucode_exit:
	.quad 0
ucode_sleep:
	.quad 0
ucode_recv:
	.quad 0
umsg:	.long 0
isolf:	.long 0
