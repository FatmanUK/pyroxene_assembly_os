// Pyroxene amd64 paging: replace the boot sector's 2 MiB
// identity map with fresh tables in .bss (zeroed at
// runtime — .bss is not in the loaded image): pml4 ->
// pdpt -> four PDs of 2 MiB pages, identity mapping
// discovered RAM up to a documented 4 GiB cap. The kernel
// map is supervisor-only; vm_task builds a per-task copy
// whose only user-visible (U/S) leaves are that task's
// own pages (U/S is ANDed across levels). Kernel tables
// live in .bss below pstart; task tables are pmm pages at
// or above it — that address test is the ownership test
// used to decide when a level must be copied.
// vm_test proves the mapping by writing a magic to the
// last page of RAM.

	.code64
	.section .text
	.global vm_init, vm_test, vm_task, pml4

vm_init:
	leaq pml4(%rip), %rdi	// zero all six table pages
	xorl %eax, %eax
	movl $(6 * 4096 / 8), %ecx
	rep stosq
	leaq pdpt(%rip), %rax
	orq $3, %rax		// P | RW (supervisor only)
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
	orq $3, %rax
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
	orq $3, %r8		// P | RW (supervisor only)
	movq %r8, (%r9,%rcx,8)
	movl $512, %r10d	// entries in this PD
2:
	movq %rax, %r8
	orq $0x83, %r8		// P | RW | PS (2 MiB,
				// supervisor only)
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

vm_task:		// %rdi user stack page -> %rax root
	pushq %rbx
	pushq %rbp
	movq %rdi, %rbp		// stack page
	call pmm_alloc		// root = kernel PML4 copy
	movq %rax, %rbx
	movq %rax, %rdi
	leaq pml4(%rip), %rsi
	movl $512, %ecx
	rep movsq
	movq %rbx, %rdi
	movq ucode(%rip), %rsi
	movl $0x05, %edx	// code: user read-only+exec
	call vm_umap
	movq %rbx, %rdi
	movq %rbp, %rsi
	movl $0x07, %edx	// stack: user read-write
	call vm_umap
	movq %rbx, %rax
	popq %rbp
	popq %rbx
	ret

vm_umap:		// %rdi root, %rsi page, %rdx leaf
	pushq %rbx	// flags: map page user-visible
	pushq %r12
	movq %rsi, %rbx		// page
	movq %rdx, %r12		// leaf flags
	xorl %ecx, %ecx		// PML4 index 0 (< 512 GiB)
	call vm_priv		// -> private PDPT
	movq %rax, %rdi
	movq %rbx, %rcx
	shrq $30, %rcx
	andq $511, %rcx
	call vm_priv		// -> private PD
	movq %rax, %rdi
	movq %rbx, %rcx
	shrq $21, %rcx
	andq $511, %rcx
	call vm_split		// -> 4 KiB PT
	movq %rbx, %rcx
	shrq $12, %rcx
	andq $511, %rcx
	orq %r12, %rbx
	movq %rbx, (%rax,%rcx,8)
	popq %r12
	popq %rbx
	ret

vm_priv:		// %rdi table, %rcx index: make the
	pushq %rbx	// child private -> %rax child; the
	pushq %rbp	// entry gains U/S (leaves decide)
	leaq (%rdi,%rcx,8), %rbp
	movq (%rbp), %rax
	movq $0x000ffffffffff000, %rbx
	andq %rbx, %rax
	cmpq pstart(%rip), %rax
	jae 1f
	movq %rax, %rsi		// kernel-owned: copy it
	call pmm_alloc
	movq %rax, %rdi
	movq %rax, %rbx
	movl $512, %ecx
	rep movsq
	movq %rbx, %rax
	movq %rax, (%rbp)
1:
	orq $7, (%rbp)
	popq %rbp
	popq %rbx
	ret

vm_split:		// %rdi PD, %rcx index: 2 MiB block
	pushq %rbx	// -> supervisor 4 KiB PT -> %rax
	pushq %rbp
	leaq (%rdi,%rcx,8), %rbp
	movq (%rbp), %rax
	testq $0x80, %rax	// already split?
	jz 2f
	movq $0x000fffffffe00000, %rbx
	andq %rax, %rbx		// block base
	call pmm_alloc
	orq $3, %rbx		// P | RW, supervisor
	movq %rax, %rdx
	movl $512, %ecx
1:
	movq %rbx, (%rdx)
	addq $8, %rdx
	addq $0x1000, %rbx
	decl %ecx
	jnz 1b
	movq %rax, (%rbp)
2:
	orq $7, (%rbp)
	movq (%rbp), %rax
	movq $0x000ffffffffff000, %rbx
	andq %rbx, %rax
	popq %rbp
	popq %rbx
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
