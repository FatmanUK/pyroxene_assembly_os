// Pyroxene amd64 paging: replace the boot sector's 2 MiB
// identity map with fresh tables in .bss (zeroed at
// runtime — .bss is not in the loaded image): pml4 ->
// pdpt -> one PD of 2 MiB pages per GiB of discovered RAM
// from a 64-entry pool (a documented 64 GiB cap; the pool
// is bss, so it costs RAM, not image bytes — _end must
// stay below the 0x80000 EBDA line). GiB 3 (0xc0000000-
// 0xffffffff) is the PCI/MMIO hole on pc machines: it
// gets no RAM blocks, only the LAPIC PDE; QEMU's E820
// never puts usable RAM there, and RAM above 4 GiB starts
// at 0x100000000. The kernel
// map is supervisor-only; vm_task builds a per-task copy
// whose only user-visible (U/S) leaves are that task's
// own pages (U/S is ANDed across levels). Kernel tables
// live in .bss below pstart; task tables are pmm pages at
// or above it — that address test is the ownership test
// used to decide when a level must be copied.
// TLB policy (CR4.PGE): ONLY the kernel-image block and
// the LAPIC PDE are global — user pages are pmm pages at
// or above pstart (2 MiB+), and no VA a task may map
// user-visible is ever covered by a global entry, or the
// stale global would shadow the per-task translation
// across the CR3 switch. Everything else is non-global
// and dies with the switch.
// vm_test proves the mapping by writing a magic to the
// last page of RAM.

	.code64
	.section .text
	.global vm_init, vm_test, vm_task, vm_free, pml4

	.set VM_GIBS, 64	// identity-map cap, in GiB

vm_init:
	leaq pml4(%rip), %rdi	// zero every table page
	xorl %eax, %eax
	movl $((2 + VM_GIBS) * 4096 / 8), %ecx
	rep stosq
	leaq pdpt(%rip), %rax
	orq $3, %rax		// P | RW (supervisor only)
	movq %rax, pml4(%rip)
	movq ram_end(%rip), %rdx	// ALL usable RAM: the
	movq $VM_GIBS << 30, %rax	// ACPI tables sit in
	cmpq %rax, %rdx		// reclaim holes between usable
	jbe 1f			// regions, so the map must
	movq %rax, %rdx		// reach the highest one's end
1:
	addq $0x1fffff, %rdx	// 2 MiB entries needed
	shrq $21, %rdx
	call vm_fill
	// Only the kernel-image block (0-2 MiB, below pstart)
	// goes global: a global entry over a VA that any task
	// maps user-visible would survive the CR3 switch and
	// shadow the task's own translation.
	orq $0x100, pds(%rip)
	// LAPIC MMIO at 0xfee00000 (GiB 3, PD entry 503):
	// uncached (PCD|PWT), kernel-only — never WB RAM.
	leaq pds + 3 * 4096(%rip), %rax
	orq $3, %rax
	movq %rax, pdpt + 24(%rip)
	movl $0xfee0019b, %eax	// P|RW|PWT|PCD|PS|G (movl:
	movq %rax, pds + 3 * 4096 + 503 * 8(%rip) // zero-ext)
	// virtio BAR4 window at 0xfe000000 (PD entry 496),
	// same recipe: pci.s REWRITES the BAR here because
	// OVMF parks it above the identity map. The window
	// must never cover 0xf0000000 — prove's neg-amd64
	// #PF address (PD entry 384) stays unmapped.
	movl $0xfe00019b, %eax
	movq %rax, pds + 3 * 4096 + 496 * 8(%rip)
	movq %cr4, %rax
	orq $0x80, %rax		// CR4.PGE: kernel pages
	movq %rax, %cr4		// survive task switches
	leaq pml4(%rip), %rax
	movq %rax, %cr3
	movq %cr4, %rax		// prove the config stuck
	testq $0x80, %rax
	jz 1f
	leaq t_ok(%rip), %rsi
	call con_puts
1:
	ret

vm_fill:			// %rdx = 2 MiB entry count
	leaq pds(%rip), %r11	// PD pool cursor
	leaq pdpt(%rip), %r9
	xorl %ecx, %ecx		// GiB index
1:
	testq %rdx, %rdx
	jz 4f
	cmpl $VM_GIBS, %ecx
	jae 4f
	movq $512, %r10		// entries this GiB
	cmpq %r10, %rdx
	jae 2f
	movq %rdx, %r10
2:
	subq %r10, %rdx
	cmpl $3, %ecx		// GiB 3 = the PCI hole: no
	je 3f			// RAM blocks (LAPIC above)
	movq %r11, %r8		// pdpt[rcx] = this pool PD
	orq $3, %r8		// P | RW (supervisor only)
	movq %r8, (%r9,%rcx,8)
	movq %rcx, %rax		// physical cursor
	shlq $30, %rax
	movq %r11, %rdi
5:
	movq %rax, %r8
	orq $0x83, %r8		// P | RW | PS (2 MiB,
	movq %r8, (%rdi)	// supervisor only)
	addq $8, %rdi
	addq $0x200000, %rax
	decq %r10
	jnz 5b
3:
	addq $4096, %r11	// GiB 3 keeps its pool PD
	incl %ecx		// (the LAPIC PDE lives there)
	jmp 1b
4:
	ret

vm_task:	// %rdi user stack page, %rsi blob code
	pushq %rbx	// page (%rdx 0) or page list (%rdx
	pushq %rbp	// its length) -> %rax root. A list
	pushq %r12	// maps at UBASE+i*4K, the blob page
	pushq %r13	// at its own PA.
	movq %rdi, %rbp		// stack page
	movq %rsi, %r12		// code page / list
	movq %rdx, %r13		// length (0 = blob)
	call pmm_alloc		// root = kernel PML4 copy
	movq %rax, %rbx
	movq %rax, %rdi
	leaq pml4(%rip), %rsi
	movl $512, %ecx
	rep movsq
	testq %r13, %r13
	jnz 2f
	movq %rbx, %rdi		// the blob page, at its PA
	movq %r12, %rsi
	movl $0x05, %edx	// code: user read-only+exec
	call vm_umap
	jmp 3f
2:
	call vm_ulist		// the list, at UBASE
3:
	movq %rbx, %rdi
	movq %rbp, %rsi
	movl $0x07, %edx	// stack: user read-write
	call vm_umap
	movq %rbx, %rax
	popq %r13
	popq %r12
	popq %rbp
	popq %rbx
	ret

vm_ulist:	// internal (vm_task's regs): map the %r13
	pushq %r14	// pages of list %r12 at UBASE on root
	xorl %r14d, %r14d	// %rbx, EL0-RO+exec
1:
	cmpq %r13, %r14
	jae 9f
	movabsq $0x4000000000, %rsi	// UBASE
	movq %r14, %rax
	shlq $12, %rax
	addq %rax, %rsi
	movq (%r12,%r14,8), %rdx
	movl $0x05, %ecx
	movq %rbx, %rdi
	call vm_umapv
	incq %r14
	jmp 1b
9:
	popq %r14
	ret

vm_umap:	// %rdi root, %rsi page, %rdx leaf flags:
	movq %rdx, %rcx		// the identity form of
	movq %rsi, %rdx		// vm_umapv — va == pa
	jmp vm_umapv

vm_umapv:	// %rdi root, %rsi va, %rdx pa, %rcx leaf
	pushq %rbx	// flags: map pa at va, user-visible
	pushq %rbp
	pushq %r12
	movq %rsi, %rbx		// va: picks every index
	movq %rdx, %rbp		// pa: lands in the leaf
	movq %rcx, %r12		// leaf flags
	movq %rbx, %rcx
	shrq $39, %rcx
	andq $511, %rcx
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
	orq %r12, %rbp
	movq %rbp, (%rax,%rcx,8)
	popq %r12
	popq %rbp
	popq %rbx
	ret

vm_tnew:	// internal: a fresh zeroed table, hung
	call pmm_alloc	// into the slot at (%rbp) -> %rax
	movq %rax, %rdi	// (the entry was non-present: above
	movq %rax, %rbx	// the identity map)
	xorl %eax, %eax
	movl $512, %ecx
	rep stosq
	movq %rbx, %rax
	movq %rax, (%rbp)
	ret

vm_priv:	// %rdi table, %rcx index: make the child
	pushq %rbx	// private -> %rax child; the entry
	pushq %rbp	// gains U/S (leaves decide). A non-
	leaq (%rdi,%rcx,8), %rbp	// present entry
	movq (%rbp), %rax	// starts a fresh zeroed table
	testq $1, %rax
	jnz 2f
	call vm_tnew
	jmp 1f
2:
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

vm_split:	// %rdi PD, %rcx index: the entry's 4 KiB
	pushq %rbx	// PT -> %rax — split a 2 MiB block,
	pushq %rbp	// adopt a table, or start a fresh
	leaq (%rdi,%rcx,8), %rbp	// zeroed one (non-
	movq (%rbp), %rax		// present entry)
	testq $1, %rax
	jnz 3f
	call vm_tnew
	jmp 2f
3:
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

vm_free:		// %rdi task root: free every table
	pushq %r13	// page the walk owns, then the root.
	movq %rdi, %r13	// Leaves are never freed here (the
	movl $4, %esi	// shared code page survives); the
	call vm_freet	// stacks go back by hand (sched.s).
	movq %r13, %rax
	call pmm_free
	popq %r13
	ret

vm_freet:		// %rdi table, %esi level (4..2):
	pushq %rbx	// free task-owned child tables,
	pushq %rbp	// depth-first. Kernel-owned levels
	pushq %r12	// (below pstart) keep their subtree.
	movq %rdi, %rbx
	movl %esi, %ebp
	xorl %r12d, %r12d
1:
	movq (%rbx,%r12,8), %rax
	testq $1, %rax		// present?
	jz 3f
	testq $0x80, %rax	// block leaf?
	jnz 3f
	movq $0x000ffffffffff000, %rdx
	andq %rdx, %rax
	cmpq pstart(%rip), %rax
	jb 3f			// kernel-owned: skip
	cmpl $2, %ebp		// PTs hold only leaves:
	jbe 2f			// no descent below a PD
	movq %rax, %rdi
	leal -1(%rbp), %esi
	pushq %rax
	call vm_freet
	popq %rax
2:
	call pmm_free		// the child table page
3:
	incq %r12
	cmpq $512, %r12
	jb 1b
	popq %r12
	popq %rbp
	popq %rbx
	ret

vm_test:			// magic to the last RAM page
	movq best_base(%rip), %rax
	addq best_len(%rip), %rax
	movq $VM_GIBS << 30, %rdx	// map cap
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
t_ok:	.asciz "PYROXENE TLB PGE OK\r\n"

	.section .bss
	.balign 4096
pml4:	.skip 4096
pdpt:	.skip 4096
pds:	.skip VM_GIBS * 4096	// one PD per GiB (bss: RAM,
				// not image bytes)
