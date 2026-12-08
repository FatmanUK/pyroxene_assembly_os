// Pyroxene arm64 user mode. A block writable at EL0 is
// never executable at EL1 (VMSAv8 rule), so EL0 code can't
// share the kernel's mapping: vm.s maps the 2 MiB window at
// mem_base+2MiB (= the pmm region's first 2 MiB, where all
// early allocations land) EL0-RWX and keeps the rest
// EL1-only. user_init copies the position-independent task
// loop into a pmm page there. svc #0 from EL0 arrives via
// trap.s el0_sync -> sys_call. ABI: nr x8, arg x0;
// 1=getticks -> x0, 2=mark(n); syscalls clobber x9-x15.
// mark increments cnt_a/cnt_b and prints the USER line
// once both are nonzero.

	.section .text
	.global user_init, sys_call, ucode

user_init:			// copy EL0 code into the window
	stp x29, x30, [sp, #-16]!
	bl pmm_alloc
	ldr x9, =ucode
	str x0, [x9]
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

// Task loop, copied to the EL0 window: PC-relative only.
// x19 (seeded) selects the counter to mark.
uloop:
	mov x8, #1		// getticks
	svc #0
	mov x8, #2		// mark(x19)
	mov x0, x19
	svc #0
	b uloop
uloop_end:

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
	eret

sys_mark:			// x0: 0 -> cnt_a, else cnt_b
	stp x29, x30, [sp, #-16]!
	cbnz x0, 1f
	ldr x9, =cnt_a
	b 2f
1:
	ldr x9, =cnt_b
2:
	ldr x10, [x9]
	add x10, x10, #1
	str x10, [x9]
	ldr x9, =cnt_a
	ldr x10, [x9]
	cbz x10, 3f
	ldr x9, =cnt_b
	ldr x10, [x9]
	cbz x10, 3f
	ldr x9, =umsg
	ldr w10, [x9]
	cbnz w10, 3f
	mov w10, #1
	str w10, [x9]
	ldr x0, =u_ok
	bl con_puts
3:
	ldp x29, x30, [sp], #16
	eret

	.section .rodata
u_ok:	.asciz "PYROXENE USER OK\r\n"

	.section .data
	.balign 8
ucode:	.quad 0
umsg:	.long 0
