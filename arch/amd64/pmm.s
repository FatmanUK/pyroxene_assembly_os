// Pyroxene amd64 physical page allocator: watermark over
// the largest usable E820 region (best_base/best_len from
// mem.s, always >=1 MiB so the 0x8000 kernel is safe).
// Pages above the identity-mapped 2 MiB are valid
// physical addresses but not yet mapped. No free list —
// a real allocator replaces this once something needs to
// return pages.

	.code64
	.section .text
	.global pmm_init, pmm_alloc, pmm_test

pmm_init:
	movq best_base(%rip), %rax
	addq $0xfff, %rax
	andq $~0xfff, %rax
	movq %rax, pmm_next(%rip)
	movq best_base(%rip), %rax
	addq best_len(%rip), %rax
	andq $~0xfff, %rax
	movq %rax, pmm_limit(%rip)
	ret

pmm_alloc:			// -> %rax: page, 0 if empty
	movq pmm_next(%rip), %rax
	cmpq pmm_limit(%rip), %rax
	jae 1f
	leaq 0x1000(%rax), %rdx
	movq %rdx, pmm_next(%rip)
	ret
1:
	xorq %rax, %rax
	ret

pmm_test:			// allocate two pages, report
	pushq %rbp
	pushq %rdi
	call pmm_alloc
	movq %rax, %rdi
	call pmm_alloc
	movq %rax, %rbp
	leaq p_a(%rip), %rsi
	call con_puts
	movq %rdi, %rax
	call con_puthex
	leaq p_b(%rip), %rsi
	call con_puts
	movq %rbp, %rax
	call con_puthex
	leaq p_nl(%rip), %rsi
	call con_puts
	popq %rdi
	popq %rbp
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
