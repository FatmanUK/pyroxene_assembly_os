// Pyroxene amd64 paging: replace the boot sector's 2 MiB
// identity map with fresh tables in .bss (zeroed at
// runtime — .bss is not in the loaded image): pml4 ->
// pdpt -> four PDs of 2 MiB pages, identity mapping
// discovered RAM up to a documented 4 GiB cap.
// vm_test proves the mapping by writing a magic to the
// last page of RAM.

	.code64
	.section .text
	.global vm_init, vm_test

vm_init:
	leaq pml4(%rip), %rdi	// zero all six table pages
	xorl %eax, %eax
	movl $(6 * 4096 / 8), %ecx
	rep stosq
	leaq pdpt(%rip), %rax
	orq $7, %rax		// P | RW | US
	movq %rax, pml4(%rip)
	movq best_base(%rip), %rdx
	addq best_len(%rip), %rdx
	movq $0x100000000, %rax	// 4 GiB map cap
	cmpq %rax, %rdx
	jbe 1f
	movq %rax, %rdx
1:
	addq $0x1fffff, %rdx	// 2 MiB entries needed
	shrq $21, %rdx
	call vm_fill
	// LAPIC MMIO at 0xfee00000 (GiB 3, PD entry 503):
	// uncached (PCD|PWT), kernel-only — never WB RAM.
	leaq pds + 3 * 4096(%rip), %rax
	orq $7, %rax
	movq %rax, pdpt + 24(%rip)
	movl $0xfee0009b, %eax	// P|RW|PWT|PCD|PS (movl:
	movq %rax, pds + 3 * 4096 + 503 * 8(%rip) // zero-ext)
	leaq pml4(%rip), %rax
	movq %rax, %cr3
	ret

vm_fill:			// %rdx = 2 MiB entry count
	leaq pds(%rip), %rdi	// current PD cursor
	leaq pdpt(%rip), %r9
	xorl %ecx, %ecx		// pdpt index
	xorq %rax, %rax		// physical address cursor
1:
	movq %rdi, %r8		// pdpt[rcx] = this PD
	orq $7, %r8		// P | RW | US
	movq %r8, (%r9,%rcx,8)
	movl $512, %r10d	// entries in this PD
2:
	movq %rax, %r8
	orq $0x87, %r8		// P | RW | US | PS (2 MiB;
				// US: ring-3 tasks, user.s)
	movq %r8, (%rdi)
	addq $8, %rdi
	addq $0x200000, %rax
	decq %rdx
	jz 3f
	decl %r10d
	jnz 2b
	incl %ecx
	cmpl $4, %ecx
	jb 1b
3:
	ret

vm_test:			// magic to the last RAM page
	movq best_base(%rip), %rax
	addq best_len(%rip), %rax
	movq $0x100000000, %rdx
	cmpq %rdx, %rax
	jbe 1f
	movq %rdx, %rax
1:
	subq $0x1000, %rax
	movl $0x50595258, (%rax)
	cmpl $0x50595258, (%rax)
	jne 2f
	leaq v_ok(%rip), %rsi
	call con_puts
2:
	ret

	.section .rodata
v_ok:	.asciz "PYROXENE VM OK\r\n"

	.section .bss
	.balign 4096
pml4:	.skip 4096
pdpt:	.skip 4096
pds:	.skip 4 * 4096
