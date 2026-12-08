// Pyroxene arm64 physical page allocator: bitmap over the
// DTB-discovered RAM region minus its first 2 MiB (DTB at
// RAM base, kernel at +0x80000). The bitmap lives at the
// region start and its own pages are marked used.
// Requires vm_init first (caches on; whole region mapped).
// bm_locate: x0 page index -> x9 byte address, w10 mask
// (clobbers x11).

	.section .text
	.global pmm_init, pmm_alloc, pmm_free, pmm_test

bm_locate:
	ldr x9, =pstart
	ldr x9, [x9]
	add x9, x9, x0, lsr #3
	and w10, w0, #7
	mov w11, #1
	lsl w10, w11, w10
	ret

pmm_init:
	stp x29, x30, [sp, #-16]!
	ldr x9, =mem_base
	ldr x0, [x9]
	add x0, x0, #0x200000	// skip DTB + kernel area
	add x0, x0, #0xfff
	and x0, x0, #~0xfff
	ldr x9, =pstart
	str x0, [x9]
	ldr x9, =mem_base
	ldr x1, [x9]
	ldr x9, =mem_size
	ldr x2, [x9]
	add x1, x1, x2
	and x1, x1, #~0xfff
	sub x1, x1, x0
	lsr x1, x1, #12
	ldr x9, =pcount
	str x1, [x9]
	add x2, x1, #7		// zero bitmap bytes
	lsr x2, x2, #3
	mov x3, x0
1:
	strb wzr, [x3], #1
	subs x2, x2, #1
	b.ne 1b
	add x2, x1, #7		// reserve bitmap's own pages
	lsr x2, x2, #3
	add x2, x2, #0xfff
	lsr x2, x2, #12
	bl pmm_reserve
	ldp x29, x30, [sp], #16
	ret

pmm_reserve:			// mark pages 0..x2-1 used
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	mov x19, #0
	mov x20, x2
1:
	cmp x19, x20
	b.hs 2f
	mov x0, x19
	bl bm_locate
	ldrb w11, [x9]
	orr w11, w11, w10
	strb w11, [x9]
	add x19, x19, #1
	b 1b
2:
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

pmm_alloc:			// -> x0 page addr, 0 full
	stp x29, x30, [sp, #-16]!
	ldr x12, =pcount
	ldr x12, [x12]
	mov x0, #0
1:
	cmp x0, x12
	b.hs 3f
	bl bm_locate
	ldrb w11, [x9]
	tst w11, w10
	b.eq 2f
	add x0, x0, #1
	b 1b
2:
	orr w11, w11, w10
	strb w11, [x9]
	ldr x9, =pmm_used
	ldr x11, [x9]
	add x11, x11, #1
	str x11, [x9]
	ldr x9, =pstart
	ldr x9, [x9]
	add x0, x9, x0, lsl #12
	ldp x29, x30, [sp], #16
	ret
3:
	mov x0, #0
	ldp x29, x30, [sp], #16
	ret

pmm_free:			// x0 page addr
	stp x29, x30, [sp, #-16]!
	ldr x9, =pstart
	ldr x9, [x9]
	sub x0, x0, x9
	lsr x0, x0, #12
	bl bm_locate
	ldrb w11, [x9]
	bic w11, w11, w10
	strb w11, [x9]
	ldr x9, =pmm_used
	ldr x11, [x9]
	sub x11, x11, #1
	str x11, [x9]
	ldp x29, x30, [sp], #16
	ret

pmm_test:			// alloc a,b; free a; c == a?
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	stp x21, x22, [sp, #-16]!
	bl pmm_alloc
	mov x19, x0
	bl pmm_alloc
	mov x20, x0
	mov x0, x19
	bl pmm_free
	bl pmm_alloc
	mov x21, x0
	ldr x0, =p_a
	bl con_puts
	mov x0, x19
	bl con_puthex
	ldr x0, =p_b
	bl con_puts
	mov x0, x20
	bl con_puthex
	ldr x0, =p_c
	bl con_puts
	mov x0, x21
	bl con_puthex
	cmp x21, x19
	b.ne 1f
	ldr x0, =p_ok
	bl con_puts
1:
	ldr x0, =p_nl
	bl con_puts
	ldp x21, x22, [sp], #16
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
p_a:	.asciz "PYROXENE PMM a="
p_b:	.asciz " b="
p_c:	.asciz " c="
p_ok:	.asciz " REUSE OK"
p_nl:	.asciz "\r\n"

	.section .data
	.global pstart		// vm_task's table-owner test
	.global pmm_used
	.balign 8
pstart:
	.quad 0
pcount:
	.quad 0
pmm_used:
	.quad 0			// pages out; the reap proof.
				// Unlocked: pmm is only ever
				// called from the one BSP main
				// thread (init, reap, respawn)
