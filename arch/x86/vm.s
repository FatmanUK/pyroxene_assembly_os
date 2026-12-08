// Pyroxene x86 paging: identity map all discovered RAM
// with 4 MiB PSE pages from one page directory in .bss
// (zeroed at runtime — .bss is not in the loaded image).
// PSE exists on every QEMU CPU model; 486-era hardware is
// out of scope. The kernel map is supervisor-only; vm_task
// builds a per-task PD copy whose 4 MiB PDE over the
// task's user pages is split into a 4 KiB PT with U/S set
// only on that task's own pages. vm_test proves the
// mapping by writing a magic to the last page of RAM.

	.code32
	.section .text
	.global vm_init, vm_test, vm_task, vm_free, pd

vm_init:
	movl $pd, %edi		// zero the directory
	xorl %eax, %eax
	movl $1024, %ecx
	rep stosl
	movl best_base, %eax	// entries = ceil(end / 4MiB)
	addl best_len, %eax
	addl $0x3fffff, %eax
	shrl $22, %eax
	movl %eax, %ecx
	movl $pd, %edi
	xorl %eax, %eax		// physical address cursor
1:
	movl %eax, %edx
	orl $0x83, %edx		// P | RW | PS (4 MiB,
				// supervisor only)
	movl %edx, (%edi)
	addl $4, %edi
	addl $0x400000, %eax
	loop 1b
	// LAPIC MMIO: 4 MiB page at 0xfec00000 (PDE 1019,
	// covers 0xfee00000) — uncached (PCD|PWT), kernel-
	// only. MMIO must never be WB-cached on real hw.
	movl $0xfec0019b, pd + 1019 * 4
	// Only the kernel-image block (PDE 0, below pstart)
	// and the LAPIC go global: a global entry over a VA a
	// task maps user-visible would survive the CR3 switch
	// and shadow the task's own translation.
	orl $0x100, pd
	movl %cr4, %eax
	orl $0x90, %eax		// CR4.PSE | CR4.PGE
	movl %eax, %cr4
	movl $pd, %eax
	movl %eax, %cr3
	movl %cr0, %eax
	orl $0x80000000, %eax	// CR0.PG
	movl %eax, %cr0
	movl %cr4, %eax		// prove the config stuck
	testl $0x80, %eax
	jz 1f
	movl $t_ok, %esi
	call con_puts
1:
	ret

vm_task:		// %ecx user stack page -> %eax root
	pushl %ebp
	pushl %ebx
	pushl %edi
	pushl %esi
	movl %ecx, %ebx		// stack page
	call pmm_alloc		// root = kernel PD copy
	movl %eax, %ebp
	movl %eax, %edi
	movl $pd, %esi
	movl $1024, %ecx
	rep movsl
	movl %ebp, %eax
	movl ucode, %ecx
	movl $0x05, %edx	// code: user read-only+exec
	call vm_umap
	movl %ebp, %eax
	movl %ebx, %ecx
	movl $0x07, %edx	// stack: user read-write
	call vm_umap
	movl %ebp, %eax
	popl %esi
	popl %edi
	popl %ebx
	popl %ebp
	ret

vm_umap:		// %eax root, %ecx page, %edx leaf
	pushl %ebp	// flags: map page user-visible
	pushl %ebx
	pushl %esi
	movl %ecx, %ebx		// page
	movl %edx, %esi		// leaf flags
	shrl $22, %ecx		// PDE index
	leal (%eax,%ecx,4), %ebp
	movl (%ebp), %eax
	testl $0x80, %eax	// still a 4 MiB block?
	jz 1f
	call vm_split		// -> 4 KiB PT
	movl %eax, (%ebp)
1:
	orl $7, (%ebp)		// U/S on the PDE; PTs decide
	movl (%ebp), %eax
	andl $0xfffff000, %eax
	movl %ebx, %ecx
	shrl $12, %ecx
	andl $1023, %ecx
	orl %esi, %ebx
	movl %ebx, (%eax,%ecx,4)
	popl %esi
	popl %ebx
	popl %ebp
	ret

vm_split:		// %eax 4 MiB PDE -> %eax 4 KiB PT
	pushl %ebx	// (supervisor entries)
	andl $0xffc00000, %eax
	movl %eax, %ebx		// block base
	call pmm_alloc
	orl $3, %ebx		// P | RW, supervisor
	movl %eax, %edx
	movl $1024, %ecx
1:
	movl %ebx, (%edx)
	addl $4, %edx
	addl $0x1000, %ebx
	loop 1b
	popl %ebx
	ret

vm_free:		// %eax task root (PD): free the
	pushl %ebx	// task-owned PTs, then the PD.
	pushl %ebp	// Leaves are never freed here (the
	movl %eax, %ebp	// shared code page survives); the
	xorl %ebx, %ebx	// stacks go back by hand (sched.s).
1:
	movl (%ebp,%ebx,4), %eax
	testl $1, %eax		// present?
	jz 2f
	testl $0x80, %eax	// 4 MiB block leaf?
	jnz 2f
	andl $0xfffff000, %eax
	cmpl pstart, %eax
	jb 2f			// kernel-owned: skip
	call pmm_free		// the task's PT
2:
	incl %ebx
	cmpl $1024, %ebx
	jb 1b
	movl %ebp, %eax
	call pmm_free
	popl %ebp
	popl %ebx
	ret

vm_test:			// magic to the last RAM page
	movl best_base, %eax
	addl best_len, %eax
	subl $0x1000, %eax
	movl $0x50595258, (%eax)
	cmpl $0x50595258, (%eax)
	jne 1f
	movl $v_ok, %esi
	call con_puts
1:
	ret

	.section .rodata
v_ok:	.asciz "PYROXENE VM OK\r\n"
t_ok:	.asciz "PYROXENE TLB PGE OK\r\n"

	.section .bss
	.balign 4096
pd:	.skip 4096
