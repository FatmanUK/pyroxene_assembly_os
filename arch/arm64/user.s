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
// tick); syscalls clobber x9-x15.
// mark increments cnt_a/cnt_b and prints the USER line
// once both are nonzero.

	.section .text
	.global user_load, sys_call, ufault
	.global ucode, ucode_probe, ucode_exit, ucode_sleep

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
	mov x11, x0
	ldr x9, =uloop
	ldr x10, =uloop_end
1:
	ldr x12, [x9], #8
	str x12, [x11], #8
	cmp x9, x10
	b.lo 1b
	mov x9, x0		// D/I coherence for new code
2:
	dc cvau, x9
	add x9, x9, #64
	cmp x9, x11
	b.lo 2b
	dsb ish
	ic iallu
	dsb ish
	isb
	ldp x29, x30, [sp], #16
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
umsg:	.long 0
isolf:	.long 0
