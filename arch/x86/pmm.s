// Pyroxene x86 physical page allocator: bitmap over the
// largest usable E820 region (best_base/best_len from
// mem.s, >=1 MiB so the 0x8000 kernel is safe). The
// bitmap lives at the region start and its own pages are
// marked used. bts/btr/bt do the bit math. Requires
// vm_init first so the whole region is mapped.

	.code32
	.section .text
	.global pmm_init, pmm_alloc, pmm_free, pmm_test

pmm_init:
	movl best_base, %eax
	addl $0x3fffff, %eax	// 4 MiB blocks: everything at
	andl $0xffc00000, %eax	// or above pstart stays
	movl %eax, pstart	// non-global (vm.s TLB policy)
	movl best_base, %edx
	addl best_len, %edx
	andl $0xfffff000, %edx
	subl %eax, %edx
	shrl $12, %edx
	movl %edx, pcount
	movl %edx, %ecx		// zero bitmap bytes
	addl $7, %ecx
	shrl $3, %ecx
	movl %ecx, %ebx
	movl pstart, %edi
	xorl %eax, %eax
	rep stosb
	movl %ebx, %eax		// reserve bitmap's own pages
	addl $4095, %eax
	shrl $12, %eax
	movl pstart, %edx
	xorl %ecx, %ecx
1:
	btsl %ecx, (%edx)
	incl %ecx
	cmpl %eax, %ecx
	jb 1b
	ret

pmm_alloc:			// -> %eax page addr, 0 full
	movl pstart, %edx
	xorl %ecx, %ecx
1:
	cmpl pcount, %ecx
	jae 2f
	btl %ecx, (%edx)
	jnc 3f
	incl %ecx
	jmp 1b
2:
	xorl %eax, %eax
	ret
3:
	btsl %ecx, (%edx)
	incl pmm_used
	movl %ecx, %eax
	shll $12, %eax
	addl pstart, %eax
	ret

pmm_free:			// %eax page addr
	subl pstart, %eax
	shrl $12, %eax
	movl pstart, %edx
	btrl %eax, (%edx)
	decl pmm_used
	ret

pmm_test:			// alloc a,b; free a; c == a?
	pushl %ebp
	pushl %edi
	call pmm_alloc
	movl %eax, %edi
	call pmm_alloc
	movl %eax, %ebp
	movl %edi, %eax
	call pmm_free
	call pmm_alloc
	pushl %eax
	movl $p_a, %esi
	call con_puts
	movl %edi, %eax
	call con_puthex
	movl $p_b, %esi
	call con_puts
	movl %ebp, %eax
	call con_puthex
	movl $p_c, %esi
	call con_puts
	movl (%esp), %eax
	call con_puthex
	popl %eax
	cmpl %edi, %eax
	jne 1f
	movl $p_ok, %esi
	call con_puts
1:
	movl $p_nl, %esi
	call con_puts
	popl %edi
	popl %ebp
	ret

	.section .rodata
p_a:	.asciz "PYROXENE PMM a="
p_b:	.asciz " b="
p_c:	.asciz " c="
p_ok:	.asciz " REUSE OK"
p_nl:	.asciz "\r\n"

	.section .data
	.global pstart		// vm_free's table-owner test
	.global pmm_used
	.balign 4
pstart:	.long 0
pcount:	.long 0
pmm_used:
	.long 0			// pages out; the reap proof.
				// Unlocked: pmm is only ever
				// called from the one main
				// thread (init, reap, respawn)
