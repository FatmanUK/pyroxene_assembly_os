// Pyroxene x86 physical page allocator: watermark over
// the largest usable E820 region (best_base/best_len from
// mem.s, always >=1 MiB so the 0x8000 kernel is safe).
// No free list yet — a real allocator replaces this once
// something needs to return pages.

	.code32
	.section .text
	.global pmm_init, pmm_alloc, pmm_test

pmm_init:
	movl best_base, %eax
	addl $0xfff, %eax
	andl $0xfffff000, %eax
	movl %eax, pmm_next
	movl best_base, %eax
	addl best_len, %eax
	andl $0xfffff000, %eax
	movl %eax, pmm_limit
	ret

pmm_alloc:			// -> %eax: page, 0 if empty
	movl pmm_next, %eax
	cmpl pmm_limit, %eax
	jae 1f
	movl %eax, %edx
	addl $0x1000, %edx
	movl %edx, pmm_next
	ret
1:
	xorl %eax, %eax
	ret

pmm_test:			// allocate two pages, report
	pushl %ebp
	pushl %edi
	call pmm_alloc
	movl %eax, %edi
	call pmm_alloc
	movl %eax, %ebp
	movl $p_a, %esi
	call con_puts
	movl %edi, %eax
	call con_puthex
	movl $p_b, %esi
	call con_puts
	movl %ebp, %eax
	call con_puthex
	movl $p_nl, %esi
	call con_puts
	popl %edi
	popl %ebp
	ret

	.section .rodata
p_a:	.asciz "PYROXENE PMM a="
p_b:	.asciz " b="
p_nl:	.asciz "\r\n"

	.section .data
	.balign 4
pmm_next:
	.long 0
pmm_limit:
	.long 0
