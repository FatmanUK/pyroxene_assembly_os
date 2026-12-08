// Pyroxene amd64 physical page allocator: bitmap over the
// largest usable E820 region (best_base/best_len from
// mem.s), capped at the 4 GiB vm.s map limit. The bitmap
// lives at the region start and its own pages are marked
// used. bts/btr/bt do the bit math. Requires vm_init
// first so the whole region is mapped.

	.code64
	.section .text
	.global pmm_init, pmm_alloc, pmm_free, pmm_test

pmm_init:
	movq best_base(%rip), %rax
	addq $0x1fffff, %rax	// 2 MiB blocks: everything at
	andq $~0x1fffff, %rax	// or above pstart stays
	movq %rax, pstart(%rip)	// non-global (vm.s TLB policy)
	movq best_base(%rip), %rdx
	addq best_len(%rip), %rdx
	movq $64 << 30, %rcx	// the vm.s VM_GIBS map cap
	cmpq %rcx, %rdx
	jbe 1f
	movq %rcx, %rdx
1:
	andq $~0xfff, %rdx
	subq %rax, %rdx
	shrq $12, %rdx
	movq %rdx, pcount(%rip)
	movq %rdx, %rcx		// zero bitmap bytes
	addq $7, %rcx
	shrq $3, %rcx
	movq %rcx, %rbx
	movq pstart(%rip), %rdi
	xorl %eax, %eax
	rep stosb
	movq %rbx, %rax		// reserve bitmap's own pages
	addq $4095, %rax
	shrq $12, %rax
	movq pstart(%rip), %rdx
	xorq %rcx, %rcx
2:
	btsq %rcx, (%rdx)
	incq %rcx
	cmpq %rax, %rcx
	jb 2b
	ret

pmm_alloc:			// -> %rax page addr, 0 full
	movq pstart(%rip), %rdx
	xorq %rcx, %rcx
1:
	cmpq pcount(%rip), %rcx
	jae 2f
	btq %rcx, (%rdx)
	jnc 3f
	incq %rcx
	jmp 1b
2:
	xorq %rax, %rax
	ret
3:
	btsq %rcx, (%rdx)
	incq pmm_used(%rip)
	movq %rcx, %rax
	shlq $12, %rax
	addq pstart(%rip), %rax
	ret

pmm_free:			// %rax page addr
	subq pstart(%rip), %rax
	shrq $12, %rax
	movq pstart(%rip), %rdx
	btrq %rax, (%rdx)
	decq pmm_used(%rip)
	ret

pmm_test:			// alloc a,b; free a; c == a?
	pushq %rbp
	pushq %rdi
	call pmm_alloc
	movq %rax, %rdi
	call pmm_alloc
	movq %rax, %rbp
	movq %rdi, %rax
	call pmm_free
	call pmm_alloc
	pushq %rax
	leaq p_a(%rip), %rsi
	call con_puts
	movq %rdi, %rax
	call con_puthex
	leaq p_b(%rip), %rsi
	call con_puts
	movq %rbp, %rax
	call con_puthex
	leaq p_c(%rip), %rsi
	call con_puts
	movq (%rsp), %rax
	call con_puthex
	popq %rax
	cmpq %rdi, %rax
	jne 1f
	leaq p_ok(%rip), %rsi
	call con_puts
1:
	leaq p_nl(%rip), %rsi
	call con_puts
	popq %rdi
	popq %rbp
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
pstart:	.quad 0
pcount:	.quad 0
pmm_used:
	.quad 0			// pages out; the reap proof.
				// Unlocked: pmm is only ever
				// called from the one BSP main
				// thread (init, reap, respawn)
