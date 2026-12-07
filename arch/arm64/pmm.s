// Pyroxene arm64 physical page allocator: watermark over
// the DTB-discovered RAM region (mem_base/mem_size from
// mem.s). The first 2 MiB are skipped: they hold the DTB
// at RAM base and the kernel at +0x80000. No free list —
// a real allocator replaces this once something needs to
// return pages.

	.section .text
	.global pmm_init, pmm_alloc, pmm_test

pmm_init:
	ldr x9, =mem_base
	ldr x0, [x9]
	ldr x9, =mem_size
	ldr x1, [x9]
	add x1, x0, x1		// region end
	and x1, x1, #~0xfff
	ldr x9, =pmm_limit
	str x1, [x9]
	add x0, x0, #0x200000	// skip DTB + kernel area
	add x0, x0, #0xfff
	and x0, x0, #~0xfff
	ldr x9, =pmm_next
	str x0, [x9]
	ret

pmm_alloc:			// -> x0: page, 0 if empty
	ldr x9, =pmm_next
	ldr x0, [x9]
	ldr x10, =pmm_limit
	ldr x10, [x10]
	cmp x0, x10
	b.hs 1f
	add x11, x0, #0x1000
	str x11, [x9]
	ret
1:
	mov x0, #0
	ret

pmm_test:			// allocate two pages, report
	stp x29, x30, [sp, #-16]!
	stp x19, x20, [sp, #-16]!
	bl pmm_alloc
	mov x19, x0
	bl pmm_alloc
	mov x20, x0
	ldr x0, =p_a
	bl con_puts
	mov x0, x19
	bl con_puthex
	ldr x0, =p_b
	bl con_puts
	mov x0, x20
	bl con_puthex
	ldr x0, =p_nl
	bl con_puts
	ldp x19, x20, [sp], #16
	ldp x29, x30, [sp], #16
	ret

	.section .rodata
p_a:	.asciz "PYROXENE PMM a="
p_b:	.asciz " b="
p_nl:	.asciz "\r\n"

	.section .data
	.balign 8
pmm_next:
	.quad 0
pmm_limit:
	.quad 0
